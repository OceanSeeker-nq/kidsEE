/// 入门测级（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/placement.js` + `server/src/routes.js` 里
/// `/placement/questions` 与 `/placement/score` 两个路由。
///
/// **为什么要测级**：新用户不知道孩子该从哪一级开始。让家长（或孩子
/// 一起）做一组从易到难的小题，按答对数给出建议起始级别。
///
/// 设计取舍（全部照搬后端，改之前先看后端注释）：
///   * **不单独建题库**，直接用 `words` 表里已有的词出题。一个词一个正确
///     答案 + 3 个同档干扰项（干扰项取其它词的 `meaning`）。
///   * 24 个级别分 **6 档**（每档 4 级），每档抽 2 题，最多 12 题。
///     做成「阶梯」而不是固定乱序：答错当前档就停，避免孩子在完全听不懂
///     的级别上被连续打击。
///   * 评分只看正确数，不做时间/音频判定（家庭版没有 ASR）。
///   * 结果只写一个**建议**级别，不改孩子当前级别 —— 由家长确认后再改，
///     避免误操作。
///
/// **为什么必须确定性洗牌（[seededShuffle]）**：
/// 评分时要把用户提交的 `wordId` 与题目对应起来。如果每次
/// [buildQuestions] 都重新随机，正确答案就对不上了。所以要按下发题目时
/// 用过的同一个 seed 重建一遍题库 —— 这就是 [score] 内部又调一次
/// [buildQuestions] 的原因。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：seed 里的家庭部分用固定字符串 `'local'`，
///     所以「同一个孩子当天测的题固定、隔天换一批」的行为保持不变。
///   * `wordsInBand` 少一个 `family_id` 条件，其余 SQL 完全一致。
library;

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 档位 → 级别区间（24 级分 6 档）。顺序即阶梯顺序，不能打乱。
const List<({String code, int from, int to, String label})> kBands =
    <({String code, int from, int to, String label})>[
  (code: 'A', from: 1, to: 4, label: '启蒙起步'),
  (code: 'B', from: 5, to: 8, label: '日常短句'),
  (code: 'C', from: 9, to: 12, label: '连续对话'),
  (code: 'D', from: 13, to: 16, label: '故事理解'),
  (code: 'E', from: 17, to: 20, label: '长句表达'),
  (code: 'F', from: 21, to: 24, label: '自由听说'),
];

/// 每档抽几题。两题刚刚好：一题偶然性太大，三题以上孩子会烦。
const int kQuestionsPerBand = 2;

/// 级别总数的上限（建议级别要夹在 1..[kMaxLevelId]）。
const int kMaxLevelId = 24;

/// 单机版的「家庭 key」。后端 seed 是 `familyId:date`，
/// 单机只有一个家庭，用固定串保证洗牌结果依然稳定可复现。
const String kLocalFamilyKey = 'local';

/// 测级数据访问层。
class PlacementRepo {
  PlacementRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 出题                                                                */
  /* ------------------------------------------------------------------ */

  /// 出题：[date] 默认今天，传历史日期可复现那天抽到的题。
  ///
  /// 返回的是**公开版**（`publicQuestions`）—— 每题去掉 `answer`，
  /// 否则前端 DevTools 一看就知道答案了。正确答案只在 [score] 内部
  /// 重建时用到。
  Future<List<Map<String, dynamic>>> buildQuestions(String date) async {
    final internal = await _buildInternal(date);
    return internal.map(_publicBand).toList(growable: false);
  }

  /* ------------------------------------------------------------------ */
  /* 评分                                                                */
  /* ------------------------------------------------------------------ */

  /// 评分并给出建议级别。
  ///
  /// [answers] 形如 `[{'wordId': 'w_x', 'answer': '苹果'}, ...]`（顺序无关，
  /// 缺题按答错算）。返回值对齐后端 `scoreAnswers()`：
  /// `suggestedLevelId` / `correct` / `total` / `percent` / `bands`。
  ///
  /// 题库为空时返回 `{'error': 'NO_QUESTIONS'}` —— 调用方据此提示
  /// 「词库里还没有词，先去上传单词再测级」。
  ///
  /// **阶梯规则**（逐段照搬后端，改动会影响所有孩子的建议级别）：
  ///   * 从最低档往上，某档**全对** → 该档算「已掌握」，继续往上，
  ///     建议级别 = 该档 `to + 1`（封顶 24）。
  ///   * 某档**部分答对** → 停在这一档的起点（`band.from`）。
  ///   * 某档**全错** → 如果上一档已全对（刚好卡在换档的坎上）就停在本档
  ///     起点；否则退回首档起点。
  ///   * 全对到顶 → 建议最后一档的起点（相当于「可以试试最高档」）。
  Future<Map<String, dynamic>> score(
    List<Map<String, dynamic>> answers, {
    String? date,
  }) async {
    // 用与取题相同的 seed（'local' + 日期）重建题库，保证正确答案对得上。
    final bands = await _buildInternal(date ?? todayString());
    if (bands.isEmpty) {
      return <String, dynamic>{'error': 'NO_QUESTIONS'};
    }

    final answerMap = <String, String>{};
    for (final a in answers) {
      final wordId = a['wordId'];
      if (wordId == null) continue;
      final answer = a['answer'];
      answerMap[wordId.toString()] = answer == null ? '' : answer.toString();
    }

    var suggestedLevelId = bands.first['from'] as int;
    Map<String, dynamic>? lastMasteredBand;
    final details = <Map<String, dynamic>>[];

    for (final band in bands) {
      final questions = band['questions'] as List<Map<String, dynamic>>;
      var correct = 0;
      for (final q in questions) {
        if (answerMap[q['wordId']] == q['answer']) correct += 1;
      }
      final total = questions.length;
      details.add(<String, dynamic>{
        'code': band['code'],
        'label': band['label'],
        'from': band['from'],
        'to': band['to'],
        'correct': correct,
        'total': total,
        'mastery': total == 0 ? 0 : (correct / total * 100).round(),
      });

      if (correct == total) {
        lastMasteredBand = band;
        final bandTo = band['to'] as int;
        suggestedLevelId = bandTo + 1 > kMaxLevelId ? kMaxLevelId : bandTo + 1;
        continue;
      }

      if (correct > 0) {
        // 部分答对：停在这一档的起点。
        suggestedLevelId = band['from'] as int;
      } else {
        // 全错：上一档已全对 → 刚好卡在这一档，停本档起点；
        // 连上一档都没掌握 → 退回首档起点（「答错不算会，但也不至于回到 1 级」）。
        suggestedLevelId = lastMasteredBand != null
            ? band['from'] as int
            : bands.first['from'] as int;
      }
      break;
    }

    // 全对到顶：建议最后一档的起点。
    if (lastMasteredBand != null && identical(lastMasteredBand, bands.last)) {
      suggestedLevelId = bands.last['from'] as int;
    }

    var totalCorrect = 0;
    var totalQuestions = 0;
    for (final d in details) {
      totalCorrect += d['correct'] as int;
      totalQuestions += d['total'] as int;
    }

    return <String, dynamic>{
      'suggestedLevelId': suggestedLevelId < 1
          ? 1
          : (suggestedLevelId > kMaxLevelId ? kMaxLevelId : suggestedLevelId),
      'correct': totalCorrect,
      'total': totalQuestions,
      'percent': totalQuestions == 0
          ? 0
          : (totalCorrect / totalQuestions * 100).round(),
      'bands': details,
    };
  }

  /* ------------------------------------------------------------------ */
  /* 结果落库                                                            */
  /* ------------------------------------------------------------------ */

  /// 保存一次测级记录，返回新记录 id。
  ///
  /// 为什么落库：家长可以回看历史（孩子是否在进步），也避免「测了不记住」
  /// 导致重复测。`detail` 存整段 `bands` 的 JSON —— 比拆列更省事，
  /// 而且这一列从来不需要被 SQL 过滤。
  Future<String> saveResult(
    String profileId,
    Map<String, dynamic> result,
  ) async {
    final id = localUid('plc');
    await _db.insert('placement_results', <String, Object?>{
      'id': id,
      'profile_id': profileId,
      'suggested_level_id': toInt(result['suggestedLevelId']),
      'correct': toInt(result['correct']),
      'total': toInt(result['total']),
      'percent': toInt(result['percent']),
      'detail': jsonEncode(result['bands'] ?? const <Object>[]),
      'created_at': nowIso(),
    });
    return id;
  }

  /// 历史测级记录，最近优先（对齐后端 `listResults()` 的 1..50 裁剪）。
  ///
  /// 键名与后端 JSON 一致（驼峰），`bands` 是解析后的数组（坏 JSON 当空数组）。
  Future<List<Map<String, dynamic>>> history(
    String profileId, {
    int limit = 10,
  }) async {
    final safeLimit = limit < 1 ? 1 : (limit > 50 ? 50 : limit);
    final rows = await _db.query(
      'placement_results',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      orderBy: 'created_at DESC',
      limit: safeLimit,
    );
    return rows
        .map(
          (r) => <String, dynamic>{
            'id': r['id'],
            'suggestedLevelId': toInt(r['suggested_level_id']),
            'correct': toInt(r['correct']),
            'total': toInt(r['total']),
            'percent': toInt(r['percent']),
            'bands': _safeJsonList(r['detail']),
            'createdAt': r['created_at'],
          },
        )
        .toList(growable: false);
  }

  /* ------------------------------------------------------------------ */
  /* 内部：题库构建                                                      */
  /* ------------------------------------------------------------------ */

  /// 内部题库（含 `answer`），供 [buildQuestions] 削掉答案、[score] 判分。
  ///
  /// 每档如果可用词不足 4 个（1 正确 + 3 干扰）就整档跳过 ——
  /// 缺干扰项的题根本没法做，宁可少一档也不要返回残缺题目。
  Future<List<Map<String, dynamic>>> _buildInternal(String date) async {
    final seed = _seedFor(kLocalFamilyKey, date);
    final bands = <Map<String, dynamic>>[];

    for (final band in kBands) {
      final pool = await _wordsInBand(band.from, band.to);
      if (pool.length < 4) continue;

      final picked = _seededShuffle(
        pool,
        '$seed:${band.code}',
      ).take(kQuestionsPerBand).toList(growable: false);

      final questions = <Map<String, dynamic>>[];
      for (final word in picked) {
        final wordId = word['id'] as String;
        final meaning = word['meaning'] as String;
        // 干扰项从同档其它词里取，保证难度相当（不会用「快乐」当「苹果」的干扰）。
        final distractors = _seededShuffle(
          pool.where((w) => w['id'] != wordId).toList(growable: false),
          '$seed:${band.code}:$wordId',
        ).take(3).map((w) => w['meaning'] as String).toList(growable: false);

        final options = _seededShuffle(
          <String>[meaning, ...distractors],
          '$seed:opt:$wordId',
        );

        questions.add(<String, dynamic>{
          'wordId': wordId,
          'text': word['text'],
          'phonetic': (word['phonetic'] as String?) ?? '',
          'levelId': toInt(word['level_id']),
          'options': options,
          // 只在内部保留正确答案，下发前由 [_publicBand] 去掉。
          'answer': meaning,
        });
      }

      bands.add(<String, dynamic>{
        'code': band.code,
        'from': band.from,
        'to': band.to,
        'label': band.label,
        'questions': questions,
      });
    }

    return bands;
  }

  /// 某档里可用的单词。
  ///
  /// 条件（对齐后端 `wordsInBand`）：活跃 + 级别在区间内 +
  /// `meaning` 非空（没有释义就没法做选择题）。
  /// 排序 `level_id, created_at` 保证同一份词库每次取到的池子顺序一致，
  /// 否则洗牌的确定性就没意义了。
  Future<List<Map<String, Object?>>> _wordsInBand(int from, int to) async {
    return _db.query(
      'words',
      columns: <String>['id', 'text', 'meaning', 'phonetic', 'level_id'],
      where: "status = 'active' AND level_id BETWEEN ? AND ? "
          "AND meaning IS NOT NULL AND meaning != ''",
      whereArgs: <Object?>[from, to],
      orderBy: 'level_id, created_at',
    );
  }

  /// 下发给客户端的版本：去掉 `answer`。
  Map<String, dynamic> _publicBand(Map<String, dynamic> band) {
    final questions = band['questions'] as List<Map<String, dynamic>>;
    return <String, dynamic>{
      'code': band['code'],
      'from': band['from'],
      'to': band['to'],
      'label': band['label'],
      'questions': questions
          .map(
            (q) => <String, dynamic>{
              'wordId': q['wordId'],
              'text': q['text'],
              'phonetic': q['phonetic'],
              'levelId': q['levelId'],
              'options': q['options'],
            },
          )
          .toList(growable: false),
    };
  }

  /// 解析 `detail`；坏 JSON 当空数组（对齐后端 `listResults()` 里的 try/catch）。
  List<dynamic> _safeJsonList(Object? text) {
    if (text == null) return const <dynamic>[];
    final raw = text.toString();
    if (raw.isEmpty) return const <dynamic>[];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : const <dynamic>[];
    } catch (_) {
      return const <dynamic>[];
    }
  }
}

/* ------------------------------------------------------------------ */
/* 确定性洗牌                                                          */
/* ------------------------------------------------------------------ */

/// 当天的题集 seed。传 date 可复现历史某天的题。
String _seedFor(String familyKey, String date) => '$familyKey:$date';

/// 确定性洗牌：同一个 [seed] 总是得到同一个顺序。
///
/// 用 **xorshift32** 而不是 `Random(seed)`：后端用的是自己实现的
/// xorshift32，两端算法一致才能保证「同一天抽到的题一样」。
/// 状态由 seed 的字符滚一遍 FNV 风格的 `state * 31 + charCode` 得到。
///
/// 返回新列表，不改入参。[seed] 全空时状态恒为 0（xorshift 会一直吐 0，
/// 等价于不洗牌）—— 与后端行为一致，这种情况只会出现在 seed 为空串时。
List<T> _seededShuffle<T>(List<T> list, String seed) {
  final copy = List<T>.of(list);
  var state = 0;
  for (var i = 0; i < seed.length; i += 1) {
    state = (state * 31 + seed.codeUnitAt(i)) & 0xFFFFFFFF;
  }

  int next() {
    // xorshift32：13 / 17 / 5 是经典的移位组合，周期 2^32-1。
    state ^= (state << 13) & 0xFFFFFFFF;
    state &= 0xFFFFFFFF;
    state ^= state >>> 17;
    state &= 0xFFFFFFFF;
    state ^= (state << 5) & 0xFFFFFFFF;
    state &= 0xFFFFFFFF;
    return state;
  }

  for (var i = copy.length - 1; i > 0; i -= 1) {
    final j = next() % (i + 1);
    final tmp = copy[i];
    copy[i] = copy[j];
    copy[j] = tmp;
  }
  return copy;
}
