/// 播单（playlists / playlist_items）的本地实现。
///
/// 翻译自后端 `server/src/routes.js` 的 `/playlists` 那一组 handler
/// （`GET/POST/PATCH/DELETE /playlists` 以及 `/items`、`/order`），
/// 以及同文件里的 `playlistSummary()` / `playlistDetail()` 两个序列化函数。
///
/// **一个播单 = 一串剧集 id**，不区分内容，所以：
///   * 加整部内容时按 `sort, episode_no` 展开成单集，
///     顺序与「剧集列表」看到的顺序完全一致（不会出现倒序）。
///   * 单个播单最多 [kMaxPlaylistItems] 集 —— 超过就不让加，
///     避免某个播单一口气塞几百集把首页拖慢。
///
/// **locked 是「家长锁」**：锁住的播单（例如家长手工挑的睡前播单）
/// 孩子端看不到（[list] 传 `parent: false` 时过滤 `locked = 0`），
/// 详情页也要家长验证过才能打开。单机版保留了这一列和过滤逻辑，
/// 只是「验证」这一步由调用方（parent gate）负责。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：`WHERE p.family_id = ?` 全部去掉。
///   * `levels.external_code` → `levels.code`（单机 schema 的列名）。
///   * 进度不在这里带（后端 `playlistDetail()` 会 LEFT JOIN `watch_progress`），
///     播放进度请用 [ContentRepo.episode] / watch_progress 相关 repo 单独取，
///     避免播单查询为了一个字段多 join 一张表。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 单个播单最多能放多少集（对齐后端 `if (count >= 500)`）。
const int kMaxPlaylistItems = 500;

/// 播单数据访问层。
class PlaylistsRepo {
  PlaylistsRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 列表 / 详情                                                         */
  /* ------------------------------------------------------------------ */

  /// 播单列表。
  ///
  /// [parent] 为 true 时是家长端：锁住的播单也返回；
  /// 为 false（孩子端）时只返回 `locked = 0` 的。
  ///
  /// 每条带两个子查询：
  ///   * `itemCount`：条目数
  ///   * `totalDurationSec`：所有单集时长之和（join `episodes`）
  /// 排序：`updated_at DESC`（最近动过的排前面，家长刚加的播单孩子马上能看到）。
  Future<List<Map<String, Object?>>> list({bool parent = false}) async {
    final rows = await _db.rawQuery(
      '''
      SELECT p.*,
        (SELECT COUNT(*) FROM playlist_items i WHERE i.playlist_id = p.id) AS item_count,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM playlist_items i
          JOIN episodes e ON e.id = i.episode_id WHERE i.playlist_id = p.id) AS total_duration_sec
      FROM playlists p
      ${parent ? '' : 'WHERE p.locked = 0'}
      ORDER BY p.updated_at DESC
      ''',
    );
    return rows.map(_summary).toList(growable: false);
  }

  /// 播单详情：摘要字段 + `items`。
  ///
  /// items 只包含 `episodes` 与 `contents` 都是 `active` 的条目
  /// （内容下架后整集不可播，留在列表里点进去只会报错）。
  /// 排序与后端一致：`pi.sort, pi.created_at`。
  ///
  /// 不存在返回 null。
  Future<Map<String, Object?>?> detail(String playlistId) async {
    final rows = await _db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[playlistId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final itemRows = await _db.rawQuery(
      '''
      SELECT pi.sort AS item_sort, e.*,
        c.title AS content_title, c.type AS media_type,
        c.cover_url AS content_cover,
        c.level_id AS content_level_id,
        l.code AS level_code
      FROM playlist_items pi
      JOIN episodes e ON e.id = pi.episode_id
      JOIN contents c ON c.id = e.content_id
      JOIN levels l ON l.id = c.level_id
      WHERE pi.playlist_id = ? AND e.status = 'active' AND c.status = 'active'
      ORDER BY pi.sort, pi.created_at
      ''',
      <Object?>[playlistId],
    );

    final items = <Map<String, Object?>>[];
    var totalDurationSec = 0;
    for (final e in itemRows) {
      final durationSec = toInt(e['duration_sec']);
      totalDurationSec += durationSec;
      items.add(<String, Object?>{
        'episodeId': e['id'],
        'contentId': e['content_id'],
        'title': e['title'],
        'coverUrl': _emptyTo(
          (e['cover_url'] as String?) ?? '',
          (e['content_cover'] as String?) ?? '',
        ),
        'mediaType': e['media_type'],
        'levelId': toInt(e['content_level_id']),
        'levelCode': e['level_code'],
        'durationSec': durationSec,
        'episodeNo': toInt(e['episode_no']),
        'sort': toInt(e['item_sort']),
      });
    }

    final detail = _summary(rows.first);
    // items 是过滤后的结果集，数量与时长都以它为准（对齐后端 handler
    // 里 `detail.itemCount = detail.items.length` 的重算）。
    detail['itemCount'] = items.length;
    detail['totalDurationSec'] = totalDurationSec;
    detail['items'] = items;
    return detail;
  }

  /* ------------------------------------------------------------------ */
  /* CRUD（家长端）                                                      */
  /* ------------------------------------------------------------------ */

  /// 新建播单。
  ///
  /// 名称必填（trim 后非空），超过 40 字截断 —— 与后端
  /// `cleanText(req.body.name, 40)` + 「请填写播单名称」的校验一致。
  /// 名称为空时返回 `{'error': 'NAME_REQUIRED'}`，由 handler 转成 400。
  ///
  /// [body] 用驼峰键：`name` / `description` / `coverUrl` / `locked`。
  Future<Map<String, Object?>> create(Map body) async {
    final name = _cleanText(body['name'], 40);
    if (name.isEmpty) return <String, Object?>{'error': 'NAME_REQUIRED'};

    final id = _uid('pl');
    final now = nowIso();
    await _db.insert('playlists', <String, Object?>{
      'id': id,
      'name': name,
      'description': _cleanText(body['description'], 200),
      'cover_url': _cleanText(body['coverUrl'], 500),
      // 后端：`req.body.locked === true || req.body.locked === '1'`。
      'locked': _flag(body['locked']) ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });

    final rows = await _db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return _summary(rows.first);
  }

  /// 修改播单。只更新 body 里出现的字段。
  ///
  /// `name` 传了但也传空的话，后端是直接拒绝（400），这里返回
  /// `{'error': 'NAME_REQUIRED'}` 让 handler 转成同样的错误。
  /// 没有任何可更新字段时不动 `updated_at`（对齐后端 `fields.length > 0`）。
  ///
  /// 播单不存在返回 null。
  Future<Map<String, Object?>?> update(String id, Map body) async {
    final rows = await _db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final fields = <String, Object?>{};
    if (body.containsKey('name')) {
      final name = _cleanText(body['name'], 40);
      if (name.isEmpty) return <String, Object?>{'error': 'NAME_REQUIRED'};
      fields['name'] = name;
    }
    if (body.containsKey('description')) {
      fields['description'] = _cleanText(body['description'], 200);
    }
    if (body.containsKey('coverUrl')) {
      fields['cover_url'] = _cleanText(body['coverUrl'], 500);
    }
    if (body.containsKey('locked')) {
      fields['locked'] = _flag(body['locked']) ? 1 : 0;
    }

    if (fields.isEmpty) return _summary(rows.first);

    fields['updated_at'] = nowIso();
    await _db.update(
      'playlists',
      fields,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );

    final updated = await _db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return _summary(updated.first);
  }

  /// 删除播单。返回是否真的删掉了。
  ///
  /// `playlist_items` 靠外键 `ON DELETE CASCADE` 一起清掉，
  /// 所以这里只删播单本身。
  Future<bool> delete(String id) async {
    final removed = await _db.delete(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return removed > 0;
  }

  /// 往播单里加东西。两种来源可以同时给：
  ///   * [episodeId]：加单集
  ///   * [contentId]：加整部内容 —— 展开成该内容下所有 **active** 单集，
  ///     按 `sort, episode_no` 排（家长在界面上看到的顺序）
  ///
  /// 规则（逐条对齐后端 `POST /playlists/:id/items`）：
  ///   * 已满 [kMaxPlaylistItems] 集 → `{'error': 'PLAYLIST_FULL'}`
  ///   * 两个 id 都没给 → `{'error': 'ITEM_REQUIRED'}`
  ///   * 单集 / 内容下架或不存在 → 静默跳过（不报错，只是不加）
  ///   * 已经在播单里的 → `INSERT OR IGNORE` 跳过，但 `sort` 依然前移
  ///     （与后端一样：sort 走了但没有真的插入，这是无害的，只是留了空隙）
  ///
  /// 成功返回 `{ok: true, added: <实际新增条数>}`。
  /// 播单不存在返回 `{'error': 'PLAYLIST_NOT_FOUND'}`。
  ///
  /// 整体一个事务：播单条目和 `updated_at` 必须一起改。
  Future<Map<String, Object?>> addItems(
    String playlistId, {
    String? episodeId,
    String? contentId,
  }) async {
    return _db.transaction((txn) async {
      final playlist = await txn.query(
        'playlists',
        columns: <String>['id'],
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
        limit: 1,
      );
      if (playlist.isEmpty) {
        return <String, Object?>{'error': 'PLAYLIST_NOT_FOUND'};
      }

      final countRows = await txn.rawQuery(
        'SELECT COUNT(*) AS n FROM playlist_items WHERE playlist_id = ?',
        <Object?>[playlistId],
      );
      if (toInt(countRows.first['n']) >= kMaxPlaylistItems) {
        return <String, Object?>{'error': 'PLAYLIST_FULL'};
      }

      final episodeIds = <String>[];
      final epId = _cleanText(episodeId, 80);
      if (epId.isNotEmpty) episodeIds.add(epId);

      final cId = _cleanText(contentId, 80);
      if (cId.isNotEmpty) {
        final rows = await txn.rawQuery(
          '''
          SELECT e.id FROM episodes e
          JOIN contents c ON c.id = e.content_id
          WHERE c.id = ? AND c.status = 'active' AND e.status = 'active'
          ORDER BY e.sort, e.episode_no
          ''',
          <Object?>[cId],
        );
        episodeIds.addAll(rows.map((r) => r['id'] as String));
      }

      if (episodeIds.isEmpty) {
        return <String, Object?>{'error': 'ITEM_REQUIRED'};
      }

      final maxRows = await txn.rawQuery(
        'SELECT COALESCE(MAX(sort), 0) AS n FROM playlist_items WHERE playlist_id = ?',
        <Object?>[playlistId],
      );
      var sort = toInt(maxRows.first['n']);
      var added = 0;
      final now = nowIso();

      for (final id in episodeIds) {
        // 每集都重新校验一次「这一集还能播吗」：
        // 展开出来的列表可能与当前库状态有细微不一致（并发下架）。
        final ok = await txn.rawQuery(
          '''
          SELECT e.id FROM episodes e
          JOIN contents c ON c.id = e.content_id
          WHERE e.id = ? AND e.status = 'active' AND c.status = 'active'
          LIMIT 1
          ''',
          <Object?>[id],
        );
        if (ok.isEmpty) continue;

        sort += 10;
        final inserted = await txn.insert(
          'playlist_items',
          <String, Object?>{
            'playlist_id': playlistId,
            'episode_id': id,
            'sort': sort,
            'created_at': now,
          },
          // 主键 (playlist_id, episode_id)：重复加入静默忽略。
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (inserted > 0) added += 1;
      }

      // 即使一条都没插进去也刷新 updated_at —— 后端就是这么做的，
      // 列表是按 updated_at 排的，家长刚操作过的播单应该冒到最前。
      await txn.update(
        'playlists',
        <String, Object?>{'updated_at': now},
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
      );

      return <String, Object?>{'ok': true, 'added': added};
    });
  }

  /// 从播单里移除一集。返回是否真的删掉了。
  Future<bool> removeItem(String playlistId, String episodeId) async {
    return _db.transaction((txn) async {
      final removed = await txn.delete(
        'playlist_items',
        where: 'playlist_id = ? AND episode_id = ?',
        whereArgs: <Object?>[playlistId, episodeId],
      );
      if (removed > 0) {
        await txn.update(
          'playlists',
          <String, Object?>{'updated_at': nowIso()},
          where: 'id = ?',
          whereArgs: <Object?>[playlistId],
        );
      }
      return removed > 0;
    });
  }

  /// 按给定顺序重排播单（`sort = (index + 1) * 10`）。
  ///
  /// 不在播单里的 id 静默跳过（对齐后端「`valid.has(id)` 才更新」），
  /// 这样前端多传 / 传错一个 id 不会把整个顺序搞乱。
  ///
  /// 播单不存在返回 false。
  Future<bool> reorder(String playlistId, List<String> episodeIds) async {
    return _db.transaction((txn) async {
      final playlist = await txn.query(
        'playlists',
        columns: <String>['id'],
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
        limit: 1,
      );
      if (playlist.isEmpty) return false;

      final rows = await txn.query(
        'playlist_items',
        columns: <String>['episode_id'],
        where: 'playlist_id = ?',
        whereArgs: <Object?>[playlistId],
      );
      final valid = <String>{
        for (final r in rows)
          if (r['episode_id'] != null) r['episode_id'] as String,
      };

      var sort = 0;
      for (final raw in episodeIds) {
        final id = _cleanText(raw, 80);
        if (!valid.contains(id)) continue;
        sort += 10;
        await txn.update(
          'playlist_items',
          <String, Object?>{'sort': sort},
          where: 'playlist_id = ? AND episode_id = ?',
          whereArgs: <Object?>[playlistId, id],
        );
      }

      await txn.update(
        'playlists',
        <String, Object?>{'updated_at': nowIso()},
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
      );
      return true;
    });
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 生成 id：`pl_xxx`（对齐后端 `uid(prefix)` / `pl_<uuid>`）。
  String _uid(String prefix) => localUid(prefix);

  /// 播单 row → 对外结构（对齐 `playlistSummary()`）。
  Map<String, Object?> _summary(Map<String, Object?> row) {
    return <String, Object?>{
      'id': row['id'],
      'name': row['name'],
      'description': row['description'],
      'coverUrl': row['cover_url'],
      'locked': toBool(row['locked']),
      'itemCount': toInt(row['item_count']),
      'totalDurationSec': toInt(row['total_duration_sec']),
      'updatedAt': row['updated_at'],
    };
  }

  /// 值 → bool：`true` / `'1'` / `'true'` 都算真（对齐后端
  /// `req.body.locked === true || req.body.locked === '1'`，这里多接受
  /// `'true'`，因为本地 UI 的开关可能存字符串）。
  bool _flag(Object? value) => toBool(value);

  /// `value` 为空时用 [fallback]（对齐后端 `a || b`）。
  String _emptyTo(String value, String fallback) =>
      value.isEmpty ? fallback : value;

  /// 对齐后端 `cleanText(value, max)`：转字符串 + trim + 截断。
  String _cleanText(Object? value, [int max = 2000]) {
    final text = (value ?? '').toString().trim();
    return text.length <= max ? text : text.substring(0, max);
  }
}
