/// 主题合集（collections / collection_items）的本地实现。
///
/// 翻译自后端 `server/src/collections.js` 全部函数，以及
/// `server/src/routes.js` 里 `/collections` 与 `/admin/collections`
/// 那组 HTTP handler 的取参 / 校验逻辑。
///
/// **合集能挂两样东西**（与后端一致）：
///   * `content_id`：整部内容 —— 探索页点进去直接看这部剧
///   * `episode_id`：单集 —— 适合「主题精选」这种跨剧集混编
///
/// **家庭版权限过滤只在这里做一次**（[detail] 传了 profile 才生效），
/// 保证合集不会泄露「禁看 / 超级别 / 非英文」内容。四道闸门与后端
/// `getCollection()` 的 filter 完全同序：
///   1. 内容必须是 `active`
///   2. 挂了单集的，那一集也必须是 `active`
///   3. `only_english` 开着时只留英文内容
///   4. `limit_level_browse` 开着时不允许超前于孩子当前级别
///   5. `content_restrictions` 里禁看的内容剔除
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：`WHERE c.family_id = ?` 全部去掉。
///   * `levels.external_code` → `levels.code`（单机 schema 的列名）。
///   * 家庭设置表叫 `app_settings`（后端是 `settings`），键名不变。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 主题合集数据访问层。
class CollectionsRepo {
  CollectionsRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 列表 / 详情                                                         */
  /* ------------------------------------------------------------------ */

  /// 合集列表。管理端用 [includeArchived] 把归档的也带出来。
  ///
  /// 每条都带 `itemCount`（子查询数 `collection_items`），
  /// 排序沿用后端：`sort, created_at`。
  Future<List<Map<String, Object?>>> list({bool includeArchived = false}) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*,
        (SELECT COUNT(*) FROM collection_items i WHERE i.collection_id = c.id) AS item_count
      FROM collections c
      ${includeArchived ? '' : "WHERE c.status = 'active'"}
      ORDER BY c.sort, c.created_at
      ''',
    );
    return rows.map(_serializeCollection).toList(growable: false);
  }

  /// 合集详情：合集本体 + 条目列表。
  ///
  /// [profile] 为 null 时不做权限过滤（管理端预览 / 列表页直接看）；
  /// 非 null 时按孩子的权限过滤条目，并且 `itemCount` 用**过滤后**的数量
  /// （对齐后端 `serializeCollection(row, { itemCount: filtered.length })`）。
  ///
  /// [profile] 只用到两个键：
  ///   * `id`：查 `profile_settings` / `content_restrictions`
  ///   * `current_level_id`：判断「超级别」
  /// 传后端的 profile JSON 或本地 `profiles` 行都能直接用。
  ///
  /// 合集不存在返回 null。
  Future<Map<String, Object?>?> detail(
    String collectionId, {
    Map<String, Object?>? profile,
  }) async {
    final rows = await _db.query(
      'collections',
      where: 'id = ?',
      whereArgs: <Object?>[collectionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final itemRows = await _db.rawQuery(
      '''
      SELECT i.id AS item_id, i.sort AS item_sort, i.content_id, i.episode_id,
        c.id AS content_id_row, c.title, c.subtitle, c.cover_url, c.level_id,
        c.language, c.type, c.status, c.content_role, c.category,
        l.code AS level_code,
        e.title AS episode_title, e.episode_no, e.duration_sec,
        e.cover_url AS episode_cover, e.status AS episode_status
      FROM collection_items i
      LEFT JOIN contents c ON c.id = i.content_id
      LEFT JOIN episodes e ON e.id = i.episode_id
      LEFT JOIN levels l ON l.id = c.level_id
      WHERE i.collection_id = ?
      ORDER BY i.sort, i.created_at
      ''',
      <Object?>[collectionId],
    );

    // 权限判断用的两三个设置项只查一次，不要每条 item 都打一遍库。
    final String? profileId = profile == null ? null : '${profile['id'] ?? ''}';
    final onlyEnglish = profile == null ? false : await _onlyEnglish(profileId!);
    final levelLimited = profile == null ? false : await _levelLimited();
    final restricted = profile == null
        ? const <String>{}
        : await _restrictedIds(profileId!);
    final currentLevelId =
        profile == null ? 0 : toInt(profile['current_level_id'] ?? profile['currentLevelId']);

    final items = <Map<String, Object?>>[];
    for (final it in itemRows) {
      final contentId = it['content_id_row'] as String?;
      // 内容被删掉（LEFT JOIN 落空）就整条丢弃，避免出现空壳条目。
      if (contentId == null || contentId.isEmpty) continue;
      if ((it['status'] as String?) != 'active') continue;

      final episodeId = it['episode_id'] as String?;
      if (episodeId != null && episodeId.isNotEmpty) {
        if ((it['episode_status'] as String?) != 'active') continue;
      }

      if (profile != null) {
        // 仅英文：`/en/i.test(language)` 的等价写法（含大小写）。
        if (onlyEnglish && !_isEnglish((it['language'] as String?) ?? '')) continue;
        // 浏览级别限制：只让孩子看「不超前于当前级别」的内容。
        if (levelLimited && toInt(it['level_id']) > currentLevelId) continue;
        // 禁看内容。
        if (restricted.contains(contentId)) continue;
      }

      final contentTitle = (it['title'] as String?) ?? '';
      final episodeTitle = (it['episode_title'] as String?) ?? '';
      final hasEpisode = episodeId != null && episodeId.isNotEmpty;
      items.add(<String, Object?>{
        'itemId': it['item_id'],
        'contentId': contentId,
        'episodeId': hasEpisode ? episodeId : null,
        // 单集条目展示成「剧名 · 集名」，一眼知道点进去是哪一集。
        'title': hasEpisode ? '$contentTitle · $episodeTitle' : contentTitle,
        'subtitle': (it['subtitle'] as String?) ?? '',
        'coverUrl': _emptyTo(
          (it['episode_cover'] as String?) ?? '',
          (it['cover_url'] as String?) ?? '',
        ),
        'mediaType': it['type'],
        'levelId': toInt(it['level_id']),
        'levelCode': it['level_code'],
        'category': it['category'],
        'durationSec': toInt(it['duration_sec']),
        'episodeNo': toInt(it['episode_no']),
      });
    }

    final detail = _serializeCollection(rows.first);
    // 有 profile 时数量要重算（过滤后的真实条数），否则会把不可见内容算进去。
    detail['itemCount'] = items.length;
    detail['items'] = items;
    return detail;
  }

  /* ------------------------------------------------------------------ */
  /* CRUD（家长端）                                                      */
  /* ------------------------------------------------------------------ */

  /// 新建合集。
  ///
  /// `body` 用驼峰键（`coverUrl` / `icon` / `sort` …），与后端 req.body 一致。
  /// `sort` 没传（或不是数字）就排到最末：`max(sort) + 10`，留出插队空间。
  ///
  /// 返回新建的合集（含 `itemCount: 0`）。`title` 必填的校验在
  /// handler 层（后端 `POST /admin/collections` 里做的），这里不重复。
  Future<Map<String, Object?>> create(Map body) async {
    final now = nowIso();
    final id = _uid('col');

    final maxRows = await _db.rawQuery(
      'SELECT COALESCE(MAX(sort), 0) AS n FROM collections',
    );
    final maxSort = toInt(maxRows.first['n']);

    await _db.insert('collections', <String, Object?>{
      'id': id,
      'title': _cleanText(body['title']),
      'subtitle': _cleanText(body['subtitle']),
      'description': _cleanText(body['description']),
      'cover_url': _cleanText(body['coverUrl']),
      'icon': _cleanText(body['icon']),
      // 后端是 `Number.isFinite(Number(body.sort)) ? Number(body.sort) : maxSort + 10`；
      // 这里用「有没有传」来判断，因为 0 也是合法 sort。
      'sort': body['sort'] == null ? maxSort + 10 : toInt(body['sort']),
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    });

    final rows = await _db.query(
      'collections',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return _serializeCollection(rows.first);
  }

  /// 修改合集。只更新 body 里出现的字段（`undefined` 的跳过）。
  ///
  /// 没有可更新字段时**不动 `updated_at`**（对齐后端「fields 为空就直接返回」）。
  /// 合集不存在返回 null。
  Future<Map<String, Object?>?> update(String id, Map body) async {
    final rows = await _db.query(
      'collections',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final existing = rows.first;

    // body 键 → 列名，顺序与后端 map 一致。
    const map = <String, String>{
      'title': 'title',
      'subtitle': 'subtitle',
      'description': 'description',
      'coverUrl': 'cover_url',
      'icon': 'icon',
      'sort': 'sort',
      'status': 'status',
    };

    final fields = <String, Object?>{};
    for (final entry in map.entries) {
      if (!body.containsKey(entry.key)) continue;
      fields[entry.value] = entry.key == 'sort'
          ? toInt(body[entry.key])
          : '${body[entry.key] ?? ''}';
    }

    if (fields.isEmpty) return _serializeCollection(existing);

    fields['updated_at'] = nowIso();
    await _db.update(
      'collections',
      fields,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );

    final updated = await _db.query(
      'collections',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return _serializeCollection(updated.first);
  }

  /// 归档合集（软删除，`status = 'archived'`）。
  ///
  /// 返回是否真的改动了（合集不存在返回 false，handler 据此回 404）。
  Future<bool> archive(String id) async {
    final changed = await _db.update(
      'collections',
      <String, Object?>{'status': 'archived', 'updated_at': nowIso()},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return changed > 0;
  }

  /// 往合集中加一条。
  ///
  /// [episodeId] 优先：给了单集就用单集所属的内容作为 `content_id`
  /// （合集条目两个字段都存，方便列表页直接展示「剧名 · 集名」）。
  ///
  /// 出错时返回 `{'error': '<CODE>'}`，与后端 `addItem()` 的返回一致，
  /// handler 按 CODE 映射成 404 / 400：
  ///   * `COLLECTION_NOT_FOUND` —— 合集不存在
  ///   * `EPISODE_NOT_FOUND`    —— 单集不存在
  ///   * `ITEM_REQUIRED`        —— 两个 id 都没给
  ///   * `CONTENT_NOT_FOUND`    —— 内容不存在
  ///   * `ALREADY_IN_COLLECTION`—— 同合集同内容同集已存在
  ///
  /// 成功时返回 `{id, contentId, episodeId}`。
  Future<Map<String, Object?>> addItem(
    String collectionId, {
    String? contentId,
    String? episodeId,
  }) async {
    final col = await _db.query(
      'collections',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[collectionId],
      limit: 1,
    );
    if (col.isEmpty) return <String, Object?>{'error': 'COLLECTION_NOT_FOUND'};

    final epId = (episodeId == null || episodeId.isEmpty) ? null : episodeId;
    var resolvedContentId =
        (contentId == null || contentId.isEmpty) ? null : contentId;

    if (epId != null) {
      final ep = await _db.query(
        'episodes',
        columns: <String>['content_id'],
        where: 'id = ?',
        whereArgs: <Object?>[epId],
        limit: 1,
      );
      if (ep.isEmpty) return <String, Object?>{'error': 'EPISODE_NOT_FOUND'};
      // 单集存在就一定是内容说了算，忽略传进来的 contentId。
      resolvedContentId = ep.first['content_id'] as String?;
    }
    if (resolvedContentId == null || resolvedContentId.isEmpty) {
      return <String, Object?>{'error': 'ITEM_REQUIRED'};
    }

    final content = await _db.query(
      'contents',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[resolvedContentId],
      limit: 1,
    );
    if (content.isEmpty) return <String, Object?>{'error': 'CONTENT_NOT_FOUND'};

    // 去重口径与后端一致：`COALESCE(episode_id, '') = ?`，
    // 即「整部内容」用空串比较，避免 NULL 不等于 NULL 导致重复插入。
    final exists = await _db.rawQuery(
      '''
      SELECT 1 AS x FROM collection_items
      WHERE collection_id = ? AND content_id = ? AND COALESCE(episode_id, '') = ?
      LIMIT 1
      ''',
      <Object?>[collectionId, resolvedContentId, epId ?? ''],
    );
    if (exists.isNotEmpty) {
      return <String, Object?>{'error': 'ALREADY_IN_COLLECTION'};
    }

    final maxRows = await _db.rawQuery(
      'SELECT COALESCE(MAX(sort), 0) AS n FROM collection_items WHERE collection_id = ?',
      <Object?>[collectionId],
    );
    final sort = toInt(maxRows.first['n']) + 10;
    final id = _uid('ci');

    await _db.insert('collection_items', <String, Object?>{
      'id': id,
      'collection_id': collectionId,
      'content_id': resolvedContentId,
      'episode_id': epId,
      'sort': sort,
      'created_at': nowIso(),
    });

    return <String, Object?>{
      'id': id,
      'contentId': resolvedContentId,
      'episodeId': epId,
    };
  }

  /// 从合集中移除一条。返回是否删掉了（合集不存在 / 条目不存在都返回 false）。
  Future<bool> removeItem(String collectionId, String itemId) async {
    final col = await _db.query(
      'collections',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[collectionId],
      limit: 1,
    );
    if (col.isEmpty) return false;

    final removed = await _db.delete(
      'collection_items',
      where: 'id = ? AND collection_id = ?',
      whereArgs: <Object?>[itemId, collectionId],
    );
    return removed > 0;
  }

  /// 按给定顺序重排条目（`sort = (index + 1) * 10`，与后端一致）。
  ///
  /// 只在**一个事务**里跑：中途失败会留下半套 order，界面上会出现
  /// 若干条 sort 相同的记录，排序就不稳定了。
  /// 合集不存在返回 false。
  Future<bool> reorder(String collectionId, List<String> itemIds) async {
    final col = await _db.query(
      'collections',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[collectionId],
      limit: 1,
    );
    if (col.isEmpty) return false;

    await _db.transaction((txn) async {
      for (var i = 0; i < itemIds.length; i++) {
        await txn.update(
          'collection_items',
          <String, Object?>{'sort': (i + 1) * 10},
          where: 'id = ? AND collection_id = ?',
          whereArgs: <Object?>[itemIds[i], collectionId],
        );
      }
    });
    return true;
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 生成 id：`col_xxx` / `ci_xxx`（对齐后端 `uid(prefix)`）。
  String _uid(String prefix) => localUid(prefix);

  /// 合集 row → 对外结构（对齐后端 `serializeCollection()`）。
  Map<String, Object?> _serializeCollection(Map<String, Object?> row) {
    return <String, Object?>{
      'id': row['id'],
      'title': row['title'],
      'subtitle': row['subtitle'],
      'description': row['description'],
      'coverUrl': row['cover_url'],
      'icon': row['icon'],
      'sort': toInt(row['sort']),
      'status': row['status'],
      'itemCount': toInt(row['item_count']),
    };
  }

  /// 「仅英文」开关：先看孩子自己的 `profile_settings.only_english`，
  /// 没有再回落到家庭级 `app_settings.only_english`（对齐
  /// `learning.onlyEnglishEnabled()`）。
  Future<bool> _onlyEnglish(String profileId) async {
    final ps = await _db.query(
      'profile_settings',
      columns: <String>['value'],
      where: 'profile_id = ? AND key = ?',
      whereArgs: <Object?>[profileId, 'only_english'],
      limit: 1,
    );
    if (ps.isNotEmpty) return _flag(ps.first['value']);

    final fs = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>['only_english'],
      limit: 1,
    );
    return fs.isEmpty ? false : _flag(fs.first['value']);
  }

  /// 「限制浏览级别」开关（家庭级设置，对齐 `browseLevelLimited()`）。
  Future<bool> _levelLimited() async {
    final rows = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>['limit_level_browse'],
      limit: 1,
    );
    return rows.isEmpty ? false : _flag(rows.first['value']);
  }

  /// 该孩子禁看的内容 id 集合（对齐 `restrictedContentIds()`）。
  Future<Set<String>> _restrictedIds(String profileId) async {
    final rows = await _db.query(
      'content_restrictions',
      columns: <String>['content_id'],
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
    );
    return <String>{
      for (final r in rows)
        if ((r['content_id'] as String?) != null) r['content_id'] as String,
    };
  }

  /// 设置值 → bool：`'1'` / `'true'` 为真（对齐后端 `flag()`）。
  bool _flag(Object? value) {
    final text = (value?.toString() ?? '').trim();
    return text == '1' || text == 'true';
  }

  /// 内容语言是不是英文（对齐 `/en/i.test(language)`）。
  bool _isEnglish(String language) => language.toLowerCase().contains('en');

  /// `value` 为空时用 [fallback]（对齐后端 `a || b`）。
  String _emptyTo(String value, String fallback) =>
      value.isEmpty ? fallback : value;

  /// 对齐后端 `cleanText(value, max)`：转字符串 + trim + 截断。
  String _cleanText(Object? value, [int max = 2000]) {
    final text = (value ?? '').toString().trim();
    return text.length <= max ? text : text.substring(0, max);
  }
}
