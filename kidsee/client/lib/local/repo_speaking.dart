/// 跟读录音 + 本地规则打分（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/speaking.js` + `server/src/routes.js` 里
/// `/recordings` 那一组路由。
///
/// **为什么用规则分而不是云端评测**（这是后端留下的设计取向，这里照搬）：
/// 家庭版不接第三方 ASR，避免额外费用与隐私外泄。规则分只看
/// 「时长是否合理 / 有没有声音 / 有没有卡顿」，目的是**鼓励孩子开口**，
/// 而不是精确打分。所以这分数叫「**开口分**」，不是「发音准确度」——
/// 读错词但语速音量正常也会拿到不错的分数。UI 文案必须把这层语义说清楚，
/// 否则家长会把它当成发音评分。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：只有一个家庭，`WHERE family_id = ?` 全部去掉。
///   * 没有 HTTP：`file_path` 存**绝对路径**（后端存的是相对
///     `RECORDING_DIR` 的文件名），`url` 恒为空串 —— 单机版没有
///     `/api/recordings/:id/audio` 这个接口可拼。
///   * 没有 `ensureRecordingDir()`：目录由调用方（录音 UI）自己建，
///     这一层只负责记库和删文件。
///
/// 「今日录音数」的口径完全照后端 `speakingStats()` + `localDayUtcRange()`：
/// `created_at` 存 UTC ISO，而「今天」是设备本地自然日，所以要把
/// 本地 00:00 / 次日 00:00 换算成 UTC 再开区间比较，
/// 否则北京时间 0–8 点录的音会被算到前一天。
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 跟读录音数据访问层。
class SpeakingRepo {
  SpeakingRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 纯计算：开口分                                                      */
  /* ------------------------------------------------------------------ */

  /// 本地规则打分（**纯函数**，不碰数据库，方便单测和预览复用）。
  ///
  /// 三块分相加，满分 100：
  ///
  /// 1. **时长匹配度 0–40**：按字符数估算预期时长（每字符 ~90ms，最少 400ms），
  ///    理想区间是预期时长的 `[0.7x, 1.8x]`，越靠近 1.15 越高分。
  ///    太短按比例线性扣（`tooShort`），太长每超出 1x 扣 8 分、最低 10（`tooLong`）。
  ///    比「只有太短才扣」严格得多 —— 读得过快/过慢都不该拿满分。
  ///
  /// 2. **音量 0–30**：没传 [peak] 时给中性分 25。
  ///    传了就真的跟着音量走：`< 0.02` 判无声（0 分，`silent`），
  ///    `< 0.08` 判小声（16 分，`quiet`），`< 0.2` 给 24，否则 30。
  ///    为什么小声还给 16 而不是 12：这是给 3–8 岁孩子用的，设备麦克风
  ///    差异大，孩子也可能只是害羞。但不能给到 30 —— 否则「大喊」和
  ///    「小声嘟嘴」分数一模一样，分不出高下。
  ///
  /// 3. **连续性 0–30**：没传 [silenceRatio] 时给中性分 28。
  ///    静音占比 `> 0.8` 判碎片化（10 分，`fragmented`），`> 0.5` 给 18，否则 30。
  ///    下限从 5 抬到 10：中间停顿多说明在想词，不是不会，不该一棍子打死。
  ///
  /// 返回值里的 `detail` 就是落库的 `score_detail`，字段名与后端完全一致
  /// （`kind` / `tooShort` / `tooLong` / `duration` / `expectedMs` /
  /// `actualMs` / `volume` / `silent` / `quiet` / `flow` / `fragmented`）。
  /// 这些字段是「给家长看的解释」，UI 可以直接翻译成人话：
  /// 「录得太短了」「声音有点小」「中间停顿有点多」。
  static ({int score, Map<String, dynamic> detail}) scoreRecording(
    int durationMs,
    String targetText, {
    double? peak,
    double? silenceRatio,
  }) {
    final text = targetText.trim();
    // 预期时长：按字符数估算，每个字符约 90ms，最少 400ms。
    final expectedMs = _max(400, text.length * 90);
    final ms = durationMs;

    final detail = <String, dynamic>{'kind': 'speaking_effort'};

    // ---- 1) 时长匹配度 0-40 ----
    final ratio = ms / expectedMs;
    double durationScoreDouble;
    if (ratio >= 0.7 && ratio <= 1.8) {
      // 落在理想区间，越靠近 1.15 越高。
      final centered = 1 - (ratio - 1.15).abs() / 0.75;
      durationScoreDouble = 30 + (centered < 0 ? 0 : centered) * 10;
    } else if (ratio < 0.7) {
      durationScoreDouble = ratio / 0.7 * 30;
      detail['tooShort'] = true;
    } else {
      // 太长：超出越多扣越多，最低 10 分。
      durationScoreDouble = 30 - (ratio - 1.8) * 8;
      if (durationScoreDouble < 10) durationScoreDouble = 10;
      detail['tooLong'] = true;
    }
    final durationScore = _round(durationScoreDouble);
    detail['duration'] = durationScore;
    detail['expectedMs'] = expectedMs;
    detail['actualMs'] = ms;

    // ---- 2) 音量 0-30：没声音直接 0 ----
    var volumeScore = 25; // 未提供时给中性分
    if (peak != null) {
      if (peak < 0.02) {
        volumeScore = 0;
        detail['silent'] = true;
      } else if (peak < 0.08) {
        volumeScore = 16;
        detail['quiet'] = true;
      } else if (peak < 0.2) {
        volumeScore = 24;
      } else {
        volumeScore = 30;
      }
    }
    detail['volume'] = volumeScore;

    // ---- 3) 连续性 0-30：静音过多扣分 ----
    var flowScore = 28;
    if (silenceRatio != null) {
      if (silenceRatio > 0.8) {
        flowScore = 10;
        detail['fragmented'] = true;
      } else if (silenceRatio > 0.5) {
        flowScore = 18;
      } else {
        flowScore = 30;
      }
    }
    detail['flow'] = flowScore;

    final raw = durationScore + volumeScore + flowScore;
    final score = raw < 0 ? 0 : (raw > 100 ? 100 : raw);

    return (score: score, detail: detail);
  }

  /* ------------------------------------------------------------------ */
  /* 写入 / 读取                                                         */
  /* ------------------------------------------------------------------ */

  /// 保存一段录音（调用方已把音频写到 [filePath]）。
  ///
  /// 打分在插入前算好，`score_detail` 存 JSON 字符串。
  /// 返回 [serialize] 过的录音结构，UI 拿到就能直接渲染。
  Future<Map<String, dynamic>> save({
    required String profileId,
    String? wordId,
    String? episodeId,
    required String targetText,
    required String filePath,
    required int durationMs,
    double? peak,
    double? silenceRatio,
  }) async {
    final id = localUid('rec');
    final scored = scoreRecording(
      durationMs,
      targetText,
      peak: peak,
      silenceRatio: silenceRatio,
    );

    final row = <String, Object?>{
      'id': id,
      'profile_id': profileId,
      'word_id': wordId,
      'episode_id': episodeId,
      'target_text': targetText,
      'file_path': filePath,
      'duration_ms': durationMs,
      'score': scored.score,
      'score_detail': jsonEncode(scored.detail),
      'created_at': nowIso(),
    };

    await _db.insert('recordings', row);
    return _serialize(row);
  }

  /// 录音列表：最近 [limit] 条（1..200，与后端 `listRecordings` 的裁剪一致）。
  Future<List<Map<String, dynamic>>> list(
    String profileId, {
    int limit = 50,
  }) async {
    final safeLimit = limit < 1 ? 1 : (limit > 200 ? 200 : limit);
    final rows = await _db.query(
      'recordings',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      orderBy: 'created_at DESC',
      limit: safeLimit,
    );
    return rows.map(_serialize).toList(growable: false);
  }

  /// 删除一条录音：**先删文件，再删记录**。
  ///
  /// 文件删不掉（不存在 / 权限问题）时只吞掉异常，行照删 ——
  /// 与后端 `deleteRecording` 的 try/catch 语义一致：数据库里留一条
  /// 指向不存在文件的记录比「删不掉」更糟。
  ///
  /// 返回该记录是否存在过（`false` 表示本来就没了，调用方可据此 404）。
  Future<bool> delete(String profileId, String recordingId) async {
    final rows = await _db.query(
      'recordings',
      where: 'id = ? AND profile_id = ?',
      whereArgs: <Object?>[recordingId, profileId],
      limit: 1,
    );
    if (rows.isEmpty) return false;

    final filePath = rows.first['file_path'] as String?;
    if (filePath != null && filePath.isNotEmpty) {
      try {
        final file = File(filePath);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {
        // 文件删不掉不影响记录删除。
      }
    }

    await _db.delete(
      'recordings',
      where: 'id = ?',
      whereArgs: <Object?>[recordingId],
    );
    return true;
  }

  /* ------------------------------------------------------------------ */
  /* 统计                                                                */
  /* ------------------------------------------------------------------ */

  /// 开口统计（对齐后端 `/profiles/:id/speaking/stats`）：
  /// `count` = 今日开口次数，`avgScore` = 今日平均分，`bestScore` = 今日最高分。
  ///
  /// ⚠️ 注意后端的字段名是 `count`，**不是** `todayCount` 也不是 `total` ——
  /// 这三个数都只统计**今天**（历史总量没有暴露给这个接口）。
  /// 启蒙报告（[routes.js] 里的 `speakingCount` / `speakingAvg`）用的也是它。
  ///
  /// 日期换算：`created_at` 是 UTC ISO，而 [date] 是本地自然日（默认今天）。
  /// 所以要把本地 00:00 / 次日 00:00 换成 UTC 再开区间比较，
  /// 否则北京时间 0–8 点录的音会被漏掉（原生 `date(created_at) = ?` 会差一天）。
  Future<Map<String, dynamic>> stats(String profileId, {String? date}) async {
    final day = date ?? logicalDate();
    final startLocal = _localMidnight(day);
    final start = nowIso(startLocal);
    final end = nowIso(startLocal.add(const Duration(days: 1)));

    final rows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS n,
        COALESCE(AVG(score), 0) AS avg_score,
        COALESCE(MAX(score), 0) AS best_score
      FROM recordings
      WHERE profile_id = ? AND created_at >= ? AND created_at < ?
      ''',
      <Object?>[profileId, start, end],
    );
    final row = rows.isEmpty ? const <String, Object?>{} : rows.first;
    return <String, dynamic>{
      'count': toInt(row['n']),
      'avgScore': _round((row['avg_score'] as num?)?.toDouble() ?? 0),
      'bestScore': toInt(row['best_score']),
    };
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 录音 row → 对外结构（对齐后端 `serializeRecording()`）。
  ///
  /// `url` 恒为空串：后端给的是 `/api/recordings/:id/audio` 这个需要鉴权的
  /// HTTP 地址，单机版没有，播放直接读 [filePath]。
  Map<String, dynamic> _serialize(Map<String, Object?> row) {
    return <String, dynamic>{
      'id': row['id'],
      'wordId': row['word_id'],
      'episodeId': row['episode_id'],
      'targetText': row['target_text'],
      'durationMs': toInt(row['duration_ms']),
      'score': toInt(row['score']),
      'scoreDetail': _safeJson(row['score_detail']),
      'filePath': row['file_path'],
      'url': '',
      'createdAt': row['created_at'],
    };
  }

  /// 解析 `score_detail`；坏 JSON 当 null（对齐后端 `safeJson()`）。
  Map<String, dynamic>? _safeJson(Object? text) {
    if (text == null) return null;
    final raw = text.toString();
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// `yyyy-MM-dd` → 该本地自然日 00:00 的 [DateTime]。
  ///
  /// 用 [parseDate] 拿到 UTC 语义的年月日，再用本地构造函数造出本地 00:00，
  /// 这样跨时区 / 夏令时都不会算歪（`localDayUtcRange` 的思路）。
  DateTime _localMidnight(String dateStr) {
    final day = parseDate(dateStr);
    return DateTime(day.year, day.month, day.day);
  }
}

/* ------------------------------------------------------------------ */
/* 小工具                                                              */
/* ------------------------------------------------------------------ */

/// `Math.max` 的 int 版。
int _max(int a, int b) => a > b ? a : b;

/// `Math.round` 的对齐：Dart 的 [double.round] 已经是「四舍五入、.5 远离零」，
/// 与 JS 的 `Math.round`（.5 向上）在正数区间一致，这里只需要包一层好读。
int _round(double value) => value.round();
