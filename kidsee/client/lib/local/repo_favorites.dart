/// 内容收藏 + 最近播放历史的本地实现。
///
/// 翻译自后端 `server/src/routes.js` 里这两组 handler：
///   * `/profiles/:profileId/favorites`（GET / POST / DELETE）
///   * `/profiles/:profileId/history`（GET / DELETE，以及单集 DELETE）
///
/// **为什么单独一个文件**：收藏和「最近播放」在产品里是同两块相邻的 UI
/// （「我的」页的收藏夹 + 「继续看」），后端也把它们的 SQL 写得几乎一模一样
/// （都是 join `episodes` / `contents` / `levels`）。放在一起可以共用
/// 级别 code 的取法，避免两处各写一份 `levels.external_code` 而写歪。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：`WHERE c.family_id = ?` 全部去掉（只有一个家庭）。
///   * `levels.external_code` → `levels.code`（单机 schema 的列名）。
///   * **没有 `content_progress` 表**：后端收藏列表里的 `viewCount`
///     来自 `LEFT JOIN content_progress`，单机版恒为 0。
///     要真实观看次数请用 `ContentRepo` / `watch_progress` 单独取。
///   * **没有 `difficulty.cambridgeFor()`**：后端 `contentSummary()` 里
///     会算一个剑桥级别映射，单机版不返回 `cambridge` 字段（UI 侧也要
///     做空值兜底）。其余字段与 `ContentRepo._summary()` 完全一致。
///
/// 关于时间口径：`favorites.created_at` / `history.updated_at` 与后端一样
/// 是 UTC ISO（[nowIso]），排序直接按字符串比较即可（ISO-8601 可比较大小）。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 内容收藏数据访问层。
class FavoritesRepo {
  FavoritesRepo(this._db);

  final Database _db;

  /// 说明：摘要序列化在 [_summary] 里，字段名与 `ContentRepo` 里的
  /// `contentSummary()` 口径逐项对齐（`id` / `type` / `title` / `coverUrl` /
  /// `levelCode` / `episodeCount` …）。为什么不直接调 `ContentRepo`：
  /// 它没有暴露「单 row → 摘要」的公开方法，而收藏列表的 SQL 又必须
  /// 自己写（要 join `favorites` 并批量数 active 单集）。
  /// 抄一份是刻意的取舍 —— 代价是加字段时要同时改两处。

  /* ------------------------------------------------------------------ */
  /* 收藏                                                                */
  /* ------------------------------------------------------------------ */

  /// 收藏列表（最近收藏的排前面，`f.created_at DESC`）。
  ///
  /// 只返回 `contents.status = 'active'` 的内容 —— 内容下架后收藏夹里
  /// 留一张点不进去的卡片比直接隐藏更糟（后端同样过滤）。
  ///
  /// 每条的结构与探索页的内容卡片一致（见 [_summary]），并额外保证：
  ///   * `favorite` 恒为 true（这个列表里的都是收藏）
  ///   * `episodeCount` 只数 active 单集
  ///   * `levelCode` 是 `levels.code`
  Future<List<Map<String, Object?>>> list(String profileId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, l.code AS level_code, l.stage AS level_stage,
        (SELECT COUNT(*) FROM episodes e
          WHERE e.content_id = c.id AND e.status = 'active') AS episode_count,
        1 AS favorite
      FROM favorites f
      JOIN contents c ON c.id = f.content_id
      JOIN levels l ON l.id = c.level_id
      WHERE f.profile_id = ? AND c.status = 'active'
      ORDER BY f.created_at DESC
      ''',
      <Object?>[profileId],
    );
    return rows.map(_summary).toList(growable: false);
  }

  /// 加收藏。返回**是否本次新增**（已收藏返回 false）。
  ///
  /// 与后端 `INSERT OR IGNORE` 语义完全一致：重复收藏不报错、不改时间戳
  /// （`created_at` 保持第一次收藏的时间，列表顺序因此稳定 ——
  /// 重复点「收藏」不会把这部内容顶到最前面）。
  ///
  /// 校验（对齐后端 POST handler）：
  ///   * 内容不存在 / 已下架 → 不写库，返回 false（后端回 404）
  ///
  /// [contentId] 会按后端 `cleanText(req.body.contentId, 64)` 的口径
  /// trim + 截断，避免前端传入超长垃圾 id。
  Future<bool> add(String profileId, String contentId) async {
    final id = _cleanText(contentId, 64);
    if (id.isEmpty) return false;

    // 只有 active 的内容能收藏：下架内容收藏了也播不了。
    final exists = await _db.query(
      'contents',
      columns: <String>['id'],
      where: "id = ? AND status = 'active'",
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (exists.isEmpty) return false;

    final before = await _exists(profileId, id);
    await _db.insert(
      'favorites',
      <String, Object?>{
        'profile_id': profileId,
        'content_id': id,
        'created_at': nowIso(),
      },
      // 主键 (profile_id, content_id) 兜底，重复收藏静默忽略。
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return !before;
  }

  /// 取消收藏。返回是否真的删掉了一行。
  ///
  /// 本来没收藏（或内容已被删除）返回 false —— 调用方通常是「取消收藏」按钮，
  /// 这个返回值主要用来决定要不要刷新列表。
  Future<bool> remove(String profileId, String contentId) async {
    final removed = await _db.delete(
      'favorites',
      where: 'profile_id = ? AND content_id = ?',
      whereArgs: <Object?>[profileId, contentId],
    );
    return removed > 0;
  }

  /// 某部内容是否已收藏。给详情页的「收藏 / 已收藏」按钮用。
  Future<bool> isFavorite(String profileId, String contentId) =>
      _exists(profileId, contentId);

  /* ------------------------------------------------------------------ */
  /* 最近播放历史                                                        */
  /* ------------------------------------------------------------------ */

  /// 最近播放（按 `updated_at` 倒序）。
  ///
  /// 字段与后端 `/profiles/:id/history` 逐字一致：
  ///   `episodeId` / `episodeTitle` / `contentId` / `contentTitle` /
  ///   `mediaType` / `levelId` / `levelCode` / `coverUrl` / `durationSec` /
  ///   `positionSec` / `updatedAt`
  ///
  /// 只返回**剧集与内容都 active** 的记录（下架的集点进去只会报错）。
  ///
  /// [limit] 按后端 `asInt(limit, 1, 100, 40)` 裁剪：默认 40，上限 100。
  Future<List<Map<String, Object?>>> history(
    String profileId, {
    int limit = 40,
  }) async {
    final safeLimit = limit < 1 ? 40 : (limit > 100 ? 100 : limit);
    final rows = await _db.rawQuery(
      '''
      SELECT h.position_sec, h.updated_at, e.id AS episode_id,
        e.title AS episode_title, e.duration_sec, e.cover_url,
        c.id AS content_id, c.title AS content_title,
        c.type, c.level_id, l.code AS level_code
      FROM history h
      JOIN episodes e ON e.id = h.episode_id
      JOIN contents c ON c.id = e.content_id
      JOIN levels l ON l.id = c.level_id
      WHERE h.profile_id = ? AND e.status = 'active' AND c.status = 'active'
      ORDER BY h.updated_at DESC
      LIMIT ?
      ''',
      <Object?>[profileId, safeLimit],
    );

    return rows
        .map(
          (r) => <String, Object?>{
            'episodeId': r['episode_id'],
            'episodeTitle': r['episode_title'],
            'contentId': r['content_id'],
            'contentTitle': r['content_title'],
            'mediaType': r['type'],
            'levelId': toInt(r['level_id']),
            'levelCode': r['level_code'],
            'coverUrl': r['cover_url'],
            'durationSec': toInt(r['duration_sec']),
            'positionSec': toInt(r['position_sec']),
            'updatedAt': r['updated_at'],
          },
        )
        .toList(growable: false);
  }

  /// 清空全部播放历史（「管理观看记录 → 全部清空」）。
  ///
  /// 注意：**只删 `history`**，不动 `watch_progress`。
  ///
  /// 为什么：`history` 是「最近播放列表」，`watch_progress` 是「这一集看到
  /// 第几分钟」。家长清列表通常是想「别让孩子看到这集了」，但如果连
  /// `watch_progress` 一起删，孩子点进去会从 0 开始重看 —— 对长音频来说
  /// 是灾难体验。要真的重置进度，请显式调用 `PlanRepo.clearHistory()`。
  Future<void> clearHistory(String profileId) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'history',
        where: 'profile_id = ?',
        whereArgs: <Object?>[profileId],
      );
    });
  }

  /// 删除一条播放历史（孩子端「最近播放」长按删除）。
  ///
  /// 返回是否真的删掉了一行。语义对齐后端
  /// `res.json({ok: true, deleted: result.changes || 0})` —— 这里把
  /// `deleted > 0` 直接作为返回值（`ok` 恒为 true，没有信息量）。
  ///
  /// 与 [clearHistory] 一样**不删 `watch_progress`**（见上面的说明）。
  Future<bool> deleteHistoryItem(String profileId, String episodeId) async {
    final removed = await _db.delete(
      'history',
      where: 'profile_id = ? AND episode_id = ?',
      whereArgs: <Object?>[profileId, episodeId],
    );
    return removed > 0;
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 这条收藏是否存在。
  Future<bool> _exists(String profileId, String contentId) async {
    final rows = await _db.query(
      'favorites',
      columns: <String>['content_id'],
      where: 'profile_id = ? AND content_id = ?',
      whereArgs: <Object?>[profileId, contentId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// row → 内容摘要（对齐后端 `contentSummary()`，与
  /// `ContentRepo._summary()` 同字段，唯有 `createdAt` / `updatedAt` 不返回，
  /// 因为后端收藏接口本来就不带）。
  Map<String, Object?> _summary(Map<String, Object?> row) {
    final tags = (row['tags'] as String?) ?? '';
    return <String, Object?>{
      'id': row['id'],
      'type': row['type'],
      'title': row['title'],
      'subtitle': row['subtitle'],
      'description': row['description'],
      'coverUrl': row['cover_url'],
      'levelId': toInt(row['level_id']),
      'levelCode': row['level_code'],
      'stage': row['level_stage'],
      'contentRole': row['content_role'],
      'ageMin': toInt(row['age_min']),
      'ageMax': toInt(row['age_max']),
      'language': row['language'],
      'category': row['category'],
      // tags 在库里是逗号串，这里拆成数组（对齐后端 split(',')）。空项丢弃，
      // 否则「a,,b」这种脏数据会渲染出一个空标签。
      'tags': tags.isEmpty
          ? const <String>[]
          : tags.split(',').where((t) => t.isNotEmpty).toList(growable: false),
      'uValue': row['u_value'],
      'status': row['status'],
      'featured': toBool(row['featured']),
      'episodeCount': toInt(row['episode_count']),
      'favorite': toBool(row['favorite']),
      // 单机没有 content_progress，观看次数恒为 0（见文件头说明）。
      'viewCount': 0,
    };
  }

  /// 对齐后端 `cleanText(value, max)`：转字符串 + trim + 截断。
  String _cleanText(Object? value, [int max = 2000]) {
    final text = (value ?? '').toString().trim();
    return text.length <= max ? text : text.substring(0, max);
  }
}
