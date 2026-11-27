/// 词句库 + 间隔重复复习（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/words.js` 的数据访问部分（`listWords` /
/// `getWord` / `reviewWord` / `wordStats` / `setFavorite` /
/// `todayHarvest` / `wordCategories` / `pickWordTask`）。
///
/// 纯计算部分（stage 推进、下次复习日、掌握判定）已经在
/// [word_logic.dart] 里了，这里只做「查库 → 调纯函数 → 写库」。
///
/// 与后端的差异（单机化时不得不做的取舍）：
///   * 没有 `family_id`：单机只有一个家庭，所有 `w.family_id = ?` 条件去掉。
///   * 没有 `first_seen_at` 列：schema 里 `word_progress` 只有 `last_seen_at`。
///   * `content_progress` / `favorites` 表在单机 schema 里没有，
///     内容侧的「看过几次 / 收藏」不在这里（见 repo_content.dart）。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';
import 'word_logic.dart';

/// 单词统计（对应后端 `wordStats()` 的返回）。
class WordStats {
  const WordStats({
    required this.total,
    required this.mastered,
    required this.learning,
    required this.due,
  });

  /// 词库总量（活跃词）。
  final int total;

  /// 已掌握。
  final int mastered;

  /// 学习中（见过但没掌握）。
  final int learning;

  /// 今天到期该复习的。
  final int due;

  Map<String, Object?> toJson() => <String, Object?>{
    'total': total,
    'mastered': mastered,
    'learning': learning,
    'due': due,
  };

  @override
  String toString() =>
      'WordStats(total: $total, mastered: $mastered, learning: $learning, due: $due)';
}

/// 词库的数据访问层。
///
/// 用 `count == 0` 表示默认值的三处（对应后端 JS 的 `|| 0`）：
/// [list] 的 `limit` / `offset` 在闭包里做上限裁剪，[pickForTask] 的
/// `count` 同样。
class WordRepo {
  WordRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 列表                                                                */
  /* ------------------------------------------------------------------ */

  /// 列表查询：按级别 / 关键词 / 收藏 / 到期筛选。
  ///
  /// 关键点（都对齐后端 `listWords()`）：
  ///   * **级别用多对多表 `word_levels` 判断**，不是只看 `words.level_id`。
  ///     一个词可能在多个阶段都要学，只看 `level_id` 会漏。
  ///     对**没有** `word_levels` 记录的词（手动新增）回退到 `level_id <= ?`。
  ///   * `favoriteOnly` 用 `EXISTS` 而不是 `JOIN`，否则统计总数时会重复计数。
  ///   * `dueOnly` 按 `next_review_date <= 今天`（今天 = 逻辑日，含 04:00 偏移）。
  ///   * 返回的 [WordItem.extra] 里带 `seenCount / correctCount / reviewStage /
  ///     nextReviewDate / mastered / favorite`，与后端 `serializeWord(row, extra)` 一致。
  Future<List<WordItem>> list({
    int? levelId,
    String? q,
    bool favoriteOnly = false,
    bool dueOnly = false,
    String? profileId,
    int limit = 40,
    int offset = 0,
  }) async {
    final where = <String>["w.status = 'active'"];
    final args = <Object?>[];

    if (levelId != null) {
      // 多对多优先；没有多对多记录的词退回 level_id 比较（与后端注释一致）。
      where.add(
        '(EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)'
        ' OR (w.level_id = ? AND NOT EXISTS '
        '(SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id)))',
      );
      args..add(levelId)..add(levelId);
    }

    final keyword = (q ?? '').trim();
    if (keyword.isNotEmpty) {
      where.add('(w.text LIKE ? OR w.meaning LIKE ?)');
      args..add('%$keyword%')..add('%$keyword%');
    }

    if (favoriteOnly) {
      // 用 EXISTS 而不是 JOIN：JOIN 会让下面的 total 统计走偏。
      where.add(
        profileId == null
            ? 'EXISTS (SELECT 1 FROM word_favorites f WHERE f.word_id = w.id)'
            : 'EXISTS (SELECT 1 FROM word_favorites f '
                'WHERE f.word_id = w.id AND f.profile_id = ?)',
      );
      if (profileId != null) args.add(profileId);
    }

    if (dueOnly) {
      // 「到期」= 有进度记录、没掌握、且下次复习日 <= 今天。
      where.add(
        profileId == null
            ? '(EXISTS (SELECT 1 FROM word_progress p0 WHERE p0.word_id = w.id '
                'AND p0.mastered = 0 AND p0.next_review_date IS NOT NULL '
                'AND p0.next_review_date <= ?))'
            : '(EXISTS (SELECT 1 FROM word_progress p0 WHERE p0.word_id = w.id '
                'AND p0.profile_id = ? AND p0.mastered = 0 '
                'AND p0.next_review_date IS NOT NULL '
                'AND p0.next_review_date <= ?))',
      );
      if (profileId != null) args.add(profileId);
      args.add(logicalDate());
    }

    // 上限裁剪：后端是 `min(max(limit || 40, 1), 200)`。
    final safeLimit = limit <= 0 ? 40 : (limit > 200 ? 200 : limit);
    final safeOffset = offset < 0 ? 0 : offset;

    // 进度 / 收藏用 LEFT JOIN 带出来。profileId 为空时传空串，
    // 保证 JOIN 条件恒假（不会串到别的孩子身上）。
    final pid = profileId ?? '';
    final rows = await _db.rawQuery(
      '''
      SELECT w.*,
        COALESCE(p.seen_count, 0) AS seen_count,
        COALESCE(p.correct_count, 0) AS correct_count,
        COALESCE(p.review_stage, 0) AS review_stage,
        p.next_review_date AS next_review_date,
        COALESCE(p.mastered, 0) AS mastered,
        CASE WHEN f.word_id IS NULL THEN 0 ELSE 1 END AS favorite
      FROM words w
      LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
      LEFT JOIN word_favorites f ON f.word_id = w.id AND f.profile_id = ?
      WHERE ${where.join(' AND ')}
      ORDER BY w.level_id, w.text
      LIMIT ? OFFSET ?
      ''',
      <Object?>[pid, pid, ...args, safeLimit, safeOffset],
    );

    return rows.map(_toItem).toList(growable: false);
  }

  /// 取单个词（含进度 / 收藏）。不存在或已下架返回 null。
  Future<WordItem?> get(String wordId, {String? profileId}) async {
    final pid = profileId ?? '';
    final rows = await _db.rawQuery(
      '''
      SELECT w.*,
        COALESCE(p.seen_count, 0) AS seen_count,
        COALESCE(p.correct_count, 0) AS correct_count,
        COALESCE(p.review_stage, 0) AS review_stage,
        p.next_review_date AS next_review_date,
        COALESCE(p.mastered, 0) AS mastered,
        CASE WHEN f.word_id IS NULL THEN 0 ELSE 1 END AS favorite
      FROM words w
      LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
      LEFT JOIN word_favorites f ON f.word_id = w.id AND f.profile_id = ?
      WHERE w.id = ? AND w.status = 'active'
      LIMIT 1
      ''',
      <Object?>[pid, pid, wordId],
    );
    if (rows.isEmpty) return null;
    return _toItem(rows.first);
  }

  /* ------------------------------------------------------------------ */
  /* 统计                                                                */
  /* ------------------------------------------------------------------ */

  /// 单词统计：已掌握 / 学习中 / 待复习。
  ///
  /// [currentLevelId] 是「级别上限」：只统计 `level_id <= currentLevelId`
  /// 的词（对齐后端 `wordStats(profileId, levelMax)`，只算孩子已经走到的地方）。
  Future<WordStats> stats(String profileId, int currentLevelId) async {
    final today = logicalDate();

    // 已学词（有 word_progress 记录）的三个分桶。
    // `seen_count > 0` 才算是「学习中」，避免一次都没答就先算进去。
    final learned = await _db.rawQuery(
      '''
      SELECT
        SUM(CASE WHEN p.mastered = 1 THEN 1 ELSE 0 END) AS mastered,
        SUM(CASE WHEN p.mastered = 0 AND p.seen_count > 0 THEN 1 ELSE 0 END) AS learning,
        SUM(CASE WHEN p.mastered = 0 AND p.next_review_date IS NOT NULL
                  AND p.next_review_date <= ? THEN 1 ELSE 0 END) AS due
      FROM word_progress p
      JOIN words w ON w.id = p.word_id AND w.status = 'active'
      WHERE p.profile_id = ? AND w.level_id <= ?
      ''',
      <Object?>[today, profileId, currentLevelId],
    );

    // 词库总量：同级别范围内所有活跃词。
    final totalRows = await _db.rawQuery(
      '''
      SELECT COUNT(1) AS n FROM words w
      WHERE w.status = 'active' AND w.level_id <= ?
      ''',
      <Object?>[currentLevelId],
    );

    final l = learned.isEmpty ? const <String, Object?>{} : learned.first;
    return WordStats(
      total: toInt(totalRows.first['n']),
      mastered: toInt(l['mastered']),
      learning: toInt(l['learning']),
      due: toInt(l['due']),
    );
  }

  /* ------------------------------------------------------------------ */
  /* 复习                                                                */
  /* ------------------------------------------------------------------ */

  /// 记录一次答题结果，推进间隔重复。
  ///
  /// 算法全部委托给 [computeReview]（stage ±1、间隔 1/2/4/7/15/30 天、
  /// mastered = stage>=5 && correct>=5），这里只负责读写。
  ///
  /// 写操作包在事务里：先读旧值，再 INSERT 或 UPDATE，避免两次读写之间
  /// 被别的调用插进来（例如孩子连点两下「我会了」）。
  Future<WordReviewResult> review({
    required String profileId,
    required String wordId,
    required bool correct,
  }) async {
    final now = nowIso();
    final today = logicalDate();

    return _db.transaction((txn) async {
      final rows = await txn.query(
        'word_progress',
        where: 'profile_id = ? AND word_id = ?',
        whereArgs: <Object?>[profileId, wordId],
        limit: 1,
      );

      final existing = rows.isEmpty ? null : rows.first;
      final result = computeReview(
        currentStage: toInt(existing?['review_stage']),
        currentCorrect: toInt(existing?['correct_count']),
        currentSeen: toInt(existing?['seen_count']),
        correct: correct,
        today: today,
      );

      if (existing == null) {
        await txn.insert(
          'word_progress',
          <String, Object?>{
            'profile_id': profileId,
            'word_id': wordId,
            'seen_count': result.seenCount,
            'correct_count': result.correctCount,
            'review_stage': result.reviewStage,
            'next_review_date': result.nextReviewDate,
            'mastered': result.mastered ? 1 : 0,
            'last_seen_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else {
        await txn.update(
          'word_progress',
          <String, Object?>{
            'seen_count': result.seenCount,
            'correct_count': result.correctCount,
            'review_stage': result.reviewStage,
            'next_review_date': result.nextReviewDate,
            'mastered': result.mastered ? 1 : 0,
            'last_seen_at': now,
          },
          where: 'profile_id = ? AND word_id = ?',
          whereArgs: <Object?>[profileId, wordId],
        );
      }

      return result;
    });
  }

  /// 把单词游戏里答错的词**提前排进待复习**（下次复习日 = 今天）。
  ///
  /// 与 [review] 的区别（这是刻意的口径）：
  ///   * **只动 `next_review_date`**，不碰 `review_stage` / `correct_count` /
  ///     `seen_count` / `mastered`。
  ///   * 原因：游戏是随机抽词、限时、多干扰项，答错往往是“手滑/干扰”而非
  ///     “真没记住”。若学复习那样降 stage，会把已掌握的词无端打回，
  ///     反而污染间隔重复的准确性。
  ///   * 没有进度记录的词，建一条「从未学过但今天到期」的最小记录
  ///     （seen=0/stage=0/mastered=0），让孩子下次复习时先过一遍。
  ///
  /// 幂等：同一个词多次答错也只是把到期日保持为今天，不会累加任何计数。
  Future<void> markWrongForReview(
    String profileId,
    Iterable<String> wordIds,
  ) async {
    final ids = wordIds.toSet().where((e) => e.isNotEmpty).toList(growable: false);
    if (ids.isEmpty) return;
    final now = nowIso();
    final today = logicalDate();

    await _db.transaction((txn) async {
      for (final wordId in ids) {
        final rows = await txn.query(
          'word_progress',
          columns: <String>['mastered', 'next_review_date'],
          where: 'profile_id = ? AND word_id = ?',
          whereArgs: <Object?>[profileId, wordId],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert(
            'word_progress',
            <String, Object?>{
              'profile_id': profileId,
              'word_id': wordId,
              'seen_count': 0,
              'correct_count': 0,
              'review_stage': 0,
              'next_review_date': today,
              'mastered': 0,
              'last_seen_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          // 只把到期日提前到「今天」，其余字段一律不动。
          // 已掌握（mastered=1）的词不强行拉回未掌握：仍然只提前到期日，
          // 由 review() 的既有规则决定是否真正重回复习。
          await txn.update(
            'word_progress',
            <String, Object?>{'next_review_date': today},
            where: 'profile_id = ? AND word_id = ?',
            whereArgs: <Object?>[profileId, wordId],
          );
        }
      }
    });
  }

  /* ------------------------------------------------------------------ */
  /* 收藏                                                                */
  /* ------------------------------------------------------------------ */

  /// 设置 / 取消收藏。幂等（重复收藏不会报错，重复取消也不会报错）。
  Future<void> setFavorite(
    String profileId,
    String wordId,
    bool favorite,
  ) async {
    await _db.transaction((txn) async {
      if (favorite) {
        // 已存在就忽略，保留最早的收藏时间。
        await txn.insert(
          'word_favorites',
          <String, Object?>{
            'profile_id': profileId,
            'word_id': wordId,
            'created_at': nowIso(),
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      } else {
        await txn.delete(
          'word_favorites',
          where: 'profile_id = ? AND word_id = ?',
          whereArgs: <Object?>[profileId, wordId],
        );
      }
    });
  }

  /* ------------------------------------------------------------------ */
  /* 今日收获                                                            */
  /* ------------------------------------------------------------------ */

  /// 今日收获：今天新接触或复习过的词（最多 50 条，最近优先）。
  ///
  /// [date] 是**自然日**（`yyyy-MM-dd`），不是逻辑日 —— 对齐后端
  /// `todayHarvest(profileId, date)` 用 `localDayUtcRange(date)` 的口径：
  /// 「今天学了几个词」应该按孩子眼里的自然日算。
  ///
  /// `last_seen_at` 存的是 UTC ISO 字符串（[nowIso]），所以这里直接把
  /// 本地自然日的 00:00 边界换算成 UTC 再比较，避免北京 0–8 点差一天。
  Future<List<WordItem>> todayHarvest(String profileId, String date) async {
    final day = parseDate(date); // UTC 语义的「年月日」
    // 本地 00:00 → UTC 瞬间。
    final startLocal = DateTime(day.year, day.month, day.day);
    final start = nowIso(startLocal);
    final end = nowIso(startLocal.add(const Duration(days: 1)));

    final rows = await _db.rawQuery(
      '''
      SELECT w.*,
        p.seen_count AS seen_count,
        p.correct_count AS correct_count,
        p.review_stage AS review_stage,
        p.next_review_date AS next_review_date,
        p.mastered AS mastered,
        0 AS favorite
      FROM word_progress p
      JOIN words w ON w.id = p.word_id AND w.status = 'active'
      WHERE p.profile_id = ? AND p.last_seen_at >= ? AND p.last_seen_at < ?
      ORDER BY p.last_seen_at DESC
      LIMIT 50
      ''',
      <Object?>[profileId, start, end],
    );

    return rows.map(_toItem).toList(growable: false);
  }

  /// 词库分类（按词数倒序），给「按主题筛词」用。
  ///
  /// 对齐后端 `wordCategories()`：空分类不返回。
  Future<List<String>> categories() async {
    final rows = await _db.rawQuery(
      '''
      SELECT category FROM words
      WHERE status = 'active' AND category <> ''
      GROUP BY category
      ORDER BY COUNT(1) DESC, category
      ''',
    );
    return rows
        .map((r) => (r['category'] as String?) ?? '')
        .where((c) => c.isNotEmpty)
        .toList(growable: false);
  }

  /* ------------------------------------------------------------------ */
  /* 计划用：挑词                                                        */
  /* ------------------------------------------------------------------ */

  /// 给「每日词汇练习」挑词，返回顺序＝出题顺序。
  ///
  /// 优先级（对齐后端 `pickWordTaskForPlan()`）：
  ///   1. **到期待复习**：有进度、未掌握、`next_review_date <= 今天`，按到期日升序。
  ///      不限制级别 —— 欠的账要先还，哪怕孩子已经升级。
  ///   2. **本阶段核心词**：`words.category LIKE '%核心%'`（官方 `core_flag` 标记）。
  ///   3. **本阶段其他词**。
  ///
  /// 后两者合并成一条 SQL，用 `CASE WHEN ... THEN 0 ELSE 1 END` 排序，
  /// 效果等价于「先核心再普通」，但少查一次库。
  ///
  /// 阶段归属用 `word_levels` 多对多判断（与 [list] 同口径），
  /// 没有多对多记录的词回退到 `level_id <= levelId`。
  ///
  /// [count] 的上限：后端 `pickWordTaskForPlan` 由「当天可用新词数」动态决定
  /// （≤3 全给、4–6 全给、≥7 给 8），这个动态计算在
  /// [PlanRepo]（repo_plan.dart）里做，这里只管按 `count` 取。
  Future<List<WordItem>> pickForTask(
    String profileId,
    int levelId,
    int count,
  ) async {
    if (count <= 0) return const <WordItem>[];
    final today = logicalDate();

    // 1) 到期待复习
    final due = await _db.rawQuery(
      '''
      SELECT w.*,
        p.seen_count AS seen_count,
        p.correct_count AS correct_count,
        p.review_stage AS review_stage,
        p.next_review_date AS next_review_date,
        p.mastered AS mastered,
        0 AS favorite
      FROM words w
      JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
      WHERE w.status = 'active' AND p.mastered = 0
        AND p.next_review_date IS NOT NULL AND p.next_review_date <= ?
      ORDER BY p.next_review_date, w.level_id
      LIMIT ?
      ''',
      <Object?>[profileId, today, count],
    );

    final picked = <Map<String, Object?>>[...due];
    if (picked.length >= count) {
      return picked.map(_toItem).toList(growable: false);
    }

    // 2) 补新词：核心词优先，其次本阶段其他词。
    final exclude = picked.map((r) => r['id'] as String).toList(growable: false);
    final notIn = exclude.isEmpty
        ? ''
        : 'AND w.id NOT IN (${List<String>.filled(exclude.length, '?').join(', ')})';

    final fresh = await _db.rawQuery(
      '''
      SELECT w.*,
        0 AS seen_count,
        0 AS correct_count,
        0 AS review_stage,
        NULL AS next_review_date,
        0 AS mastered,
        0 AS favorite
      FROM words w
      LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
      WHERE w.status = 'active' AND p.word_id IS NULL
        AND (
          EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)
          OR (w.level_id <= ? AND NOT EXISTS
              (SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id))
        )
        $notIn
      ORDER BY
        CASE WHEN w.category LIKE '%核心%' THEN 0 ELSE 1 END,
        w.level_id DESC,
        w.text
      LIMIT ?
      ''',
      <Object?>[
        profileId,
        levelId,
        levelId,
        ...exclude,
        count - picked.length,
      ],
    );

    picked.addAll(fresh);
    return picked.map(_toItem).toList(growable: false);
  }

  /* ------------------------------------------------------------------ */
  /* 家长端后台（对齐 /admin/words 的增删改）                              */
  /* ------------------------------------------------------------------ */

  /// 管理端词表：按级别 / 类型 / 关键词筛选，含已归档（[status] 传 `all` 看全部）。
  /// 对齐后端 `GET /admin/words`：`ORDER BY level_id, text LIMIT 500`。
  Future<List<WordItem>> adminList({
    String status = 'active',
    int? levelId,
    String? kind,
    String? q,
    int limit = 500,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != 'all') {
      where.add('status = ?');
      args.add(status);
    }
    if (levelId != null) {
      where.add('level_id = ?');
      args.add(levelId);
    }
    if (kind != null && kind.isNotEmpty) {
      where.add('kind = ?');
      args.add(kind);
    }
    final keyword = (q ?? '').trim();
    if (keyword.isNotEmpty) {
      where.add('(text LIKE ? OR meaning LIKE ?)');
      args.add('%$keyword%');
      args.add('%$keyword%');
    }
    final rows = await _db.query(
      'words',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'level_id, text',
      limit: limit.clamp(1, 500),
    );
    return rows.map(_toItem).toList(growable: false);
  }

  /// 新建一个词。对齐后端 `createWord()`：`kind` 只认 `sentence` / `word`。
  Future<WordItem> create(Map<String, dynamic> body) async {
    final now = nowIso();
    // 局部小工具：后端 `String(x || '') .trim()` 的等价写法。
    String str(Object? v) => (v ?? '').toString().trim();
    final id = (body['id'] ?? '').toString().trim();
    final wordId = id.isEmpty ? localUid('w') : id;
    await _db.insert('words', <String, Object?>{
      'id': wordId,
      'kind': body['kind'] == 'sentence' ? 'sentence' : 'word',
      'text': str(body['text']),
      'phonetic': str(body['phonetic']),
      'meaning': str(body['meaning']),
      'example': str(body['example']),
      'example_meaning': str(body['exampleMeaning']),
      'image_url': str(body['imageUrl']),
      'audio_url': str(body['audioUrl']),
      'level_id': body['levelId'] == null ? null : toInt(body['levelId']),
      'at_sec': toInt(body['atSec']),
      'category': str(body['category']),
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    });
    final created = await get(wordId);
    if (created == null) throw StateError('创建后读不到词：$wordId');
    return created;
  }

  /// 改词。只写传入的字段（部分更新），返回改后的词；不存在返回 null。
  Future<WordItem?> update(String wordId, Map<String, dynamic> body) async {
    final exists = await _db.query(
      'words',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[wordId],
      limit: 1,
    );
    if (exists.isEmpty) return null;
    const map = <String, String>{
      'kind': 'kind',
      'text': 'text',
      'phonetic': 'phonetic',
      'meaning': 'meaning',
      'example': 'example',
      'exampleMeaning': 'example_meaning',
      'imageUrl': 'image_url',
      'audioUrl': 'audio_url',
      'levelId': 'level_id',
      'atSec': 'at_sec',
      'category': 'category',
      'status': 'status',
    };
    final values = <String, Object?>{};
    map.forEach((key, col) {
      if (body.containsKey(key)) values[col] = body[key];
    });
    if (values.isNotEmpty) {
      values['updated_at'] = nowIso();
      await _db.update('words', values, where: 'id = ?', whereArgs: <Object?>[wordId]);
    }
    return get(wordId);
  }

  /// 归档（软删）。
  Future<void> archive(String wordId) async {
    await _db.update(
      'words',
      <String, Object?>{'status': 'archived', 'updated_at': nowIso()},
      where: 'id = ?',
      whereArgs: <Object?>[wordId],
    );
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// row → [WordItem]，附加字段塞进 `extra`（对齐 `serializeWord(row, extra)`）。
  WordItem _toItem(Map<String, Object?> row) {
    return serializeWord(
      row,
      extra: <String, Object?>{
        'seenCount': toInt(row['seen_count']),
        'correctCount': toInt(row['correct_count']),
        'reviewStage': toInt(row['review_stage']),
        'nextReviewDate': row['next_review_date'],
        'mastered': toBool(row['mastered']),
        'favorite': toBool(row['favorite']),
      },
    )!;
  }
}
