/// 晋级挑战（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/challenges.js`。
///
/// 规则（对齐原版「目标达成触发进阶挑战，家长确认」）：
///   * 当前级别进度达到阈值（[kChallengeThreshold]）且该级别无待处理挑战时，
///     自动创建一条 `pending` 挑战。
///   * 家长 accept → 孩子升到下一级，挑战记为 `accepted`。
///   * 家长 decline → 挑战记为 `declined`，不再对同一级别重复触发。
///   * 最高级 P24 不产生挑战。
///
/// **和 `repo_plan.dart` 的进度是两件事，别搞混**：
/// `repo_plan` 的 percent 是「今天这份计划完成了多少」，
/// 这里的 percent 是「当前级别的**核心内容**看了几遍」—— 达标才配晋级。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：挑战天然只属于一个孩子。
///   * 没有 `content_progress` 表（单机 schema 没有这张表），
///     所以下面 [_levelProgress] 用 [kCoreTargetViews] × 核心内容数 作为分母
///     的标准口径，分子一律取 0 —— 详见该方法的注释。
///   * 没有 profile 对象：后端 `checkLevelChallenge(profile)` /
///     `decideChallenge(profile, ...)` 吃的是整个 profile row，
///     这里改成显式传 `(profileId, currentLevelId)`，见 [check]。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 晋级阈值：当前级别进度百分比（对齐后端 `THRESHOLD = 100`）。
const int kChallengeThreshold = 100;

/// 最高级别 id（对齐后端硬编码的 `24`，即 P24）。
const int kMaxLevelId = 24;

/// 每个核心内容要「看满几遍」才算一遍进度（对齐后端 `core.length * 3` 里的 3）。
const int kCoreTargetViews = 3;

/// 晋级挑战数据访问层。
class ChallengesRepo {
  ChallengesRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 查询 / 触发                                                         */
  /* ------------------------------------------------------------------ */

  /// 检查并创建待处理挑战；返回当前 pending 挑战（若有）。
  ///
  /// 端口自后端 `checkLevelChallenge(profile)`。**签名变了**：
  /// 后端要吃整个 profile row（`profile.id` + `profile.current_level_id`），
  /// 单机版没有 profile 对象，所以直接把这两个字段摊平成参数 ——
  /// 调用方传自己手上的孩子 id 与级别 id 即可，避免为了一个函数去查整行。
  ///
  /// 流程（顺序不能换）：
  ///   1. 已有 pending 挑战 → 直接返回它（**不**重复建，UI 也不会闪）
  ///   2. 已经是最高级 → null
  ///   3. 进度不足阈值 → null
  ///   4. 这个级别曾经触发过（哪怕后来被 declined）→ null
  ///   5. 插入 pending 挑战
  ///
  /// 第 4 步是「同一级别只触发一次」的口径，表上还有
  /// `UNIQUE (profile_id, from_level_id)` 兜底：并发下插入会失败，
  /// 这里吞掉异常返回 null（对齐后端的 try/catch）。
  Future<Map<String, dynamic>?> check(
    String profileId,
    int currentLevelId,
  ) async {
    final existing = await _pendingRow(profileId);
    if (existing != null) return _serialize(existing);

    if (currentLevelId >= kMaxLevelId) return null;

    // 进度查询放在插入之前、事务之外：它只读，且失败时不该留下半条挑战。
    final progress = await _levelProgress(profileId, currentLevelId);
    if (progress == null) return null;
    final percent = progress.percent;
    if (percent < kChallengeThreshold) return null;

    final tried = await _db.query(
      'level_challenges',
      columns: <String>['id'],
      where: 'profile_id = ? AND from_level_id = ?',
      whereArgs: <Object?>[profileId, currentLevelId],
      limit: 1,
    );
    if (tried.isNotEmpty) return null;

    final id = localUid('chal');
    try {
      await _db.insert('level_challenges', <String, Object?>{
        'id': id,
        'profile_id': profileId,
        'from_level_id': currentLevelId,
        'to_level_id': currentLevelId + 1,
        'status': 'pending',
        // 理由直接写给孩子家长看，说明为什么可以晋级了。
        'trigger_reason': '核心内容已看满 $kCoreTargetViews 遍，当前级别进度 $percent%',
        'created_at': nowIso(),
        'decided_at': null,
      });
    } catch (_) {
      // UNIQUE(profile_id, from_level_id) 撞了就说明别人已经建过，
      // 等价于「不需要再建」，返回 null 与后端一致。
      return null;
    }

    final created = await _db.query(
      'level_challenges',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (created.isEmpty) return null;
    return _serialize(await _withLevelCodes(created.first));
  }

  /// 挑战列表（最近 20 条，新的在前）。
  ///
  /// 对齐后端 `listChallenges()`：家长端「挑战记录」用它，
  /// 所以只取 20 条 —— 再多也没人往下翻。
  Future<List<Map<String, dynamic>>> list(String profileId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, lf.code AS from_code, lt.code AS to_code
      FROM level_challenges c
      JOIN levels lf ON lf.id = c.from_level_id
      JOIN levels lt ON lt.id = c.to_level_id
      WHERE c.profile_id = ?
      ORDER BY c.created_at DESC LIMIT 20
      ''',
      <Object?>[profileId],
    );
    return rows.map(_serialize).toList(growable: false);
  }

  /* ------------------------------------------------------------------ */
  /* 家长处理                                                            */
  /* ------------------------------------------------------------------ */

  /// 处理挑战（家长 accept / decline）。
  ///
  /// 返回 `{ok, reason?, challenge?}`：
  ///   * `ok = false` 时 `reason` 是给家长看的中文说明
  ///   * `ok = true` 时 `challenge` 是处理后的挑战快照
  ///
  /// **accept 会真的升级**：`profiles.current_level_id` 改成
  /// `to_level_id`（封顶 [kMaxLevelId]）。改级别和改挑战状态必须在
  /// 同一个事务里 —— 否则可能出现「挑战记成 accepted 但孩子没升级」，
  /// 而 `UNIQUE(profile_id, from_level_id)` 又不允许再触发一次，
  /// 孩子就被永久卡在旧级别了。
  Future<Map<String, dynamic>> decide(
    String profileId,
    String challengeId, {
    required bool accept,
  }) async {
    return _db.transaction((txn) async {
      final rows = await txn.query(
        'level_challenges',
        where: 'id = ? AND profile_id = ?',
        whereArgs: <Object?>[challengeId, profileId],
        limit: 1,
      );
      if (rows.isEmpty) {
        return <String, dynamic>{'ok': false, 'reason': '没有找到这个挑战'};
      }
      final row = rows.first;
      if ((row['status'] as String?) != 'pending') {
        return <String, dynamic>{'ok': false, 'reason': '这个挑战已经处理过了'};
      }

      final now = nowIso();

      if (!accept) {
        await txn.update(
          'level_challenges',
          <String, Object?>{'status': 'declined', 'decided_at': now},
          where: 'id = ?',
          whereArgs: <Object?>[challengeId],
        );
        return <String, dynamic>{
          'ok': true,
          'challenge': _serialize(<String, Object?>{
            ...row,
            'status': 'declined',
            'decided_at': now,
          }),
        };
      }

      // 升级：以挑战里记录的 to_level_id 为准（不是 current + 1），
      // 这样家长隔几天才点确认也不会跳错级别；同时封顶最高级。
      final rawNext = toInt(row['to_level_id']);
      final nextLevel = rawNext > kMaxLevelId ? kMaxLevelId : rawNext;

      await txn.update(
        'level_challenges',
        <String, Object?>{'status': 'accepted', 'decided_at': now},
        where: 'id = ?',
        whereArgs: <Object?>[challengeId],
      );
      await txn.update(
        'profiles',
        <String, Object?>{'current_level_id': nextLevel, 'updated_at': now},
        where: 'id = ?',
        whereArgs: <Object?>[profileId],
      );

      return <String, dynamic>{
        'ok': true,
        // 注意：这里用的是**表里的原始行**，还没有 join 出 from_code /
        // to_code。事务里再查一次 levels 会让代码难读，而决定后的挑战
        // 快照对 UI 只需要状态；要 code 的话 list() 会给全。
        'challenge': _serialize(<String, Object?>{
          ...row,
          'status': 'accepted',
          'decided_at': now,
        }),
      };
    });
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 当前 pending 挑战（带级别 code），没有返回 null。
  Future<Map<String, Object?>?> _pendingRow(String profileId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, lf.code AS from_code, lt.code AS to_code
      FROM level_challenges c
      JOIN levels lf ON lf.id = c.from_level_id
      JOIN levels lt ON lt.id = c.to_level_id
      WHERE c.profile_id = ? AND c.status = 'pending'
      ORDER BY c.created_at DESC LIMIT 1
      ''',
      <Object?>[profileId],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 给一行挑战补上 `from_code` / `to_code`（join levels）。
  Future<Map<String, Object?>> _withLevelCodes(Map<String, Object?> row) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, lf.code AS from_code, lt.code AS to_code
      FROM level_challenges c
      JOIN levels lf ON lf.id = c.from_level_id
      JOIN levels lt ON lt.id = c.to_level_id
      WHERE c.id = ?
      ''',
      <Object?>[row['id']],
    );
    return rows.isEmpty ? row : rows.first;
  }

  /// 级别进度的完整视图（供首页 / 成长页“核心三遍”卡片直接渲染）。
  ///
  /// 返回与后端 `levelProgress()` 一致的 JSON 形状：
  /// `{level, coreCount, targetViews, views, percent, items}`。
  /// `items` 是每个核心内容的 `{contentId, title, coverUrl, viewCount, done}`，
  /// 供 UI 列“哪几部还差几遍”。
  Future<Map<String, dynamic>?> levelProgressDetail(
    String profileId,
    Map<String, dynamic> levelJson,
  ) async {
    final levelId = toInt(levelJson['id']);
    if (levelId <= 0) {
      return <String, dynamic>{
        'level': levelJson,
        'coreCount': 0,
        'targetViews': 0,
        'views': 0,
        'percent': 0,
        'items': const <Object?>[],
      };
    }

    final core = await _db.query(
      'contents',
      columns: <String>['id', 'title', 'cover_url'],
      where: "level_id = ? AND content_role = 'core' AND status = 'active'",
      whereArgs: <Object?>[levelId],
      orderBy: 'created_at',
    );
    if (core.isEmpty) {
      return <String, dynamic>{
        'level': levelJson,
        'coreCount': 0,
        'targetViews': 0,
        'views': 0,
        'percent': 0,
        'items': const <Object?>[],
      };
    }

    final ids = core.map((r) => r['id'] as String).toList(growable: false);
    final counts = await _viewCounts(profileId, ids);

    final items = <Map<String, dynamic>>[];
    var views = 0;
    for (var i = 0; i < core.length; i++) {
      final raw = counts[i];
      final capped = raw > kCoreTargetViews ? kCoreTargetViews : raw;
      views += capped;
      items.add(<String, dynamic>{
        'contentId': core[i]['id'],
        'title': core[i]['title'],
        'coverUrl': core[i]['cover_url'] ?? '',
        'viewCount': raw,
        'done': capped >= kCoreTargetViews,
      });
    }
    final targetViews = core.length * kCoreTargetViews;
    final percent = targetViews == 0
        ? 0
        : ((views / targetViews) * 100).round().clamp(0, 100);
    return <String, dynamic>{
      'level': levelJson,
      'coreCount': core.length,
      'targetViews': targetViews,
      'views': views,
      'percent': percent,
      'items': items,
    };
  }

  /// 级别进度（晋级挑战的触发判断用）。
  ///
  /// 后端 `learning.js` 的 `levelProgress(profileId, levelId)` 算法是：
  ///   * 分母 = 该级别「核心内容」数量 × [kCoreTargetViews]（每个看满 3 遍）
  ///   * 分子 = 每个内容 `content_progress.view_count` 封顶 3 之后求和
  ///   * `percent = min(100, round(分子 / 分母 * 100))`
  ///
  /// v3 起 `content_progress` 表已有，分子来自真实观看次数。
  Future<_LevelProgress?> _levelProgress(
    String profileId,
    int levelId,
  ) async {
    final levels = await _db.query(
      'levels',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[levelId],
      limit: 1,
    );
    // 级别不存在 → 没有进度可言（对齐后端 `if (!level) return null`）。
    if (levels.isEmpty) return null;

    final core = await _db.query(
      'contents',
      columns: <String>['id'],
      where: "level_id = ? AND content_role = 'core' AND status = 'active'",
      whereArgs: <Object?>[levelId],
    );
    final targetViews = core.length * kCoreTargetViews;
    if (targetViews == 0) {
      return _LevelProgress(coreCount: 0, targetViews: 0, views: 0);
    }

    final counts = await _viewCounts(
      profileId,
      core.map((r) => r['id'] as String).toList(growable: false),
    );
    var views = 0;
    for (final count in counts) {
      // 每个内容封顶 3 遍：不然一集反复看就能把进度刷满。
      views += count > kCoreTargetViews ? kCoreTargetViews : count;
    }

    return _LevelProgress(
      coreCount: core.length,
      targetViews: targetViews,
      views: views,
    );
  }

  /// 取「某孩子看过这些内容几次」。
  ///
  /// 数据源：`content_progress.view_count`（v3 起有这张表）。没记录的
  /// contentId 给 0。入参与返回同长度、同顺序。
  Future<List<int>> _viewCounts(String profileId, List<String> contentIds) async {
    if (contentIds.isEmpty) return const <int>[];
    final placeholders = List<String>.filled(contentIds.length, '?').join(', ');
    final rows = await _db.rawQuery(
      'SELECT content_id, view_count FROM content_progress '
      'WHERE profile_id = ? AND content_id IN ($placeholders)',
      <Object?>[profileId, ...contentIds],
    );
    final byId = <String, int>{
      for (final r in rows)
        (r['content_id'] as String? ?? ''): toInt(r['view_count']),
    };
    return <int>[for (final id in contentIds) byId[id] ?? 0];
  }

  /// row → 对外结构（对齐后端 `serializeChallenge`）。
  ///
  /// `fromLevelCode` / `toLevelCode` 在没 join 到 levels 时给 null：
  /// UI 用 code（P1 / P2）展示，用 id 兜底排序。
  Map<String, dynamic> _serialize(Map<String, Object?> row) {
    return <String, dynamic>{
      'id': row['id'],
      'fromLevelId': toInt(row['from_level_id']),
      'toLevelId': toInt(row['to_level_id']),
      'fromLevelCode': row['from_code'],
      'toLevelCode': row['to_code'],
      'status': row['status'],
      'triggerReason': row['trigger_reason'],
      'createdAt': row['created_at'],
      'decidedAt': row['decided_at'],
    };
  }
}

/// 级别进度快照（内部用）。
class _LevelProgress {
  const _LevelProgress({
    required this.coreCount,
    required this.targetViews,
    required this.views,
  });

  /// 该级别的核心内容数量。
  final int coreCount;

  /// 目标观看次数（`coreCount * 3`）。
  final int targetViews;

  /// 已达成的观看次数（每个内容封顶 3）。
  final int views;

  /// 进度百分比，封顶 100（对齐后端 `Math.min(100, Math.round(...))`）。
  int get percent => targetViews == 0
      ? 0
      : ((views / targetViews) * 100).round().clamp(0, 100);
}
