/// 内容库（视频 / 音频 / 剧集 / 字幕 / 官方排课）的本地查询。
///
/// 翻译自后端 `server/src/routes.js` 里的 `contentSummary()` /
/// `contentDetail()` / `subtitleTracksFor()` / `playlistDetail()` 的 SQL 部分，
/// 以及 `official_schedule` 的读取。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `content_progress` / `favorites` 表，所以 `viewCount` / `favorite`
///     不再返回。播放进度改用 `watch_progress`（这是单机 schema 里有的）。
///   * 没有 `seasons` / `playlists` 表，content 详情里不含季信息。
///   * 用 `levels.code` 代替后端的 `levels.external_code`（单机 schema 的列名）。
///
/// 返回值统一用 `Map<String, Object?>`（驼峰键，与后端 JSON 一致），
/// 这样 UI 侧从「HTTP + jsonDecode」切到本地时字段名不用改。
library;

import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 内容库数据访问层。
///
/// 所有方法返回的 Map 键名都是驼峰（`levelCode` / `coverUrl` …），
/// 值与后端 JSON 对齐，方便和现有 UI 代码共用。
class ContentRepo {
  ContentRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 列表 / 详情                                                         */
  /* ------------------------------------------------------------------ */

  /// 内容列表。全部参数可选，都不传就是「全部活跃内容」。
  ///
  /// * [levelId] 精确匹配某个阶段
  /// * [type] `video` / `audio`
  /// * [category] 精确匹配分类
  /// * [q] 在标题 / 副标题里模糊搜
  ///
  /// 排序沿用后端 `contentSummary` 列表的口径：级别 → 精选优先 → 最新。
  /// 每条带 `levelCode`（join `levels.code`）和 `episodeCount`。
  Future<List<Map<String, Object?>>> list({
    int? levelId,
    String? type,
    String? category,
    String? q,
    int limit = 24,
    int offset = 0,
  }) async {
    final where = <String>["c.status = 'active'"];
    final args = <Object?>[];

    if (levelId != null) {
      where.add('c.level_id = ?');
      args.add(levelId);
    }
    if (type != null && type.isNotEmpty) {
      where.add('c.type = ?');
      args.add(type);
    }
    if (category != null && category.isNotEmpty) {
      where.add('c.category = ?');
      args.add(category);
    }
    final keyword = (q ?? '').trim();
    if (keyword.isNotEmpty) {
      where.add('(c.title LIKE ? OR c.subtitle LIKE ?)');
      args..add('%$keyword%')..add('%$keyword%');
    }

    // 后端是 `asInt(limit, 1, 100, 24)`。
    final safeLimit = limit <= 0 ? 24 : (limit > 100 ? 100 : limit);
    final safeOffset = offset < 0 ? 0 : offset;

    final rows = await _db.rawQuery(
      '''
      SELECT c.*, l.code AS level_code, l.stage AS level_stage,
        (SELECT COUNT(1) FROM episodes e
          WHERE e.content_id = c.id AND e.status = 'active') AS episode_count
      FROM contents c
      JOIN levels l ON l.id = c.level_id
      WHERE ${where.join(' AND ')}
      ORDER BY c.level_id, c.featured DESC, c.created_at DESC
      LIMIT ? OFFSET ?
      ''',
      <Object?>[...args, safeLimit, safeOffset],
    );

    return rows.map(_summary).toList(growable: false);
  }

  /// 内容详情：内容本体 + `levelCode` + 剧集列表。
  ///
  /// 剧集带 `watch_progress` 的续播位置（`progressSec` / `completed`）。
  /// 已下架返回 null。
  Future<Map<String, Object?>?> get(String contentId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, l.code AS level_code, l.stage AS level_stage,
        (SELECT COUNT(1) FROM episodes e
          WHERE e.content_id = c.id AND e.status = 'active') AS episode_count
      FROM contents c
      JOIN levels l ON l.id = c.level_id
      WHERE c.id = ? AND c.status = 'active'
      LIMIT 1
      ''',
      <Object?>[contentId],
    );
    if (rows.isEmpty) return null;

    final detail = _summary(rows.first);
    detail['episodes'] = await episodes(contentId);
    return detail;
  }

  /// 某条内容的剧集列表（按 sort / episode_no 升序）。
  ///
  /// 每条带：
  ///   * `mediaAvailable` / `hasMedia`：有 `media_url` 才能播
  ///   * `progressSec` / `completed`：来自 `watch_progress`（不传 profileId 时为 0/false）
  ///   * `subtitles`：字幕轨数组（见 [subtitles]）
  Future<List<Map<String, Object?>>> episodes(String contentId) async {
    final contentRows = await _db.query(
      'contents',
      columns: <String>['cover_url'],
      where: 'id = ?',
      whereArgs: <Object?>[contentId],
      limit: 1,
    );
    final contentCover =
        contentRows.isEmpty ? '' : (contentRows.first['cover_url'] as String? ?? '');

    final rows = await _db.query(
      'episodes',
      where: "content_id = ? AND status = 'active'",
      whereArgs: <Object?>[contentId],
      orderBy: 'sort, episode_no',
    );

    final result = <Map<String, Object?>>[];
    for (final e in rows) {
      final epId = e['id'] as String;
      final mediaUrl = (e['media_url'] as String?) ?? '';
      result.add(<String, Object?>{
        'id': epId,
        'contentId': e['content_id'],
        'title': e['title'],
        'episodeNo': toInt(e['episode_no']),
        'durationSec': toInt(e['duration_sec']),
        'coverUrl': _emptyTo((e['cover_url'] as String?) ?? '', contentCover),
        'mediaUrl': mediaUrl,
        'status': e['status'],
        'mediaAvailable': mediaUrl.isNotEmpty,
        'hasMedia': mediaUrl.isNotEmpty,
        'isExternal': mediaUrl.isNotEmpty,
        'subtitleUrl': (e['subtitle_url'] as String?) ?? '',
        'sort': toInt(e['sort']),
        // 续播位置：单机版没有 content_progress，于是直接不给偏移
        // （watch_progress 需要 profileId，见 [episodeProgress]）。
        'progressSec': 0,
        'completed': false,
      });
    }
    return result;
  }

  /// 某一集的详情。带出所属内容的 `type`（video / audio）与 `levelCode`。
  ///
  /// 播放页要拿 `type` 决定用视频还是音频播放器，所以必须 join 出来。
  /// 不存在 / 已下架返回 null。
  Future<Map<String, Object?>?> episode(String episodeId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT e.*,
        c.id AS content_id, c.title AS content_title, c.type AS media_type,
        c.cover_url AS content_cover, c.level_id AS content_level_id,
        c.content_role AS content_role, c.language AS content_language,
        c.category AS content_category, c.status AS content_status,
        c.description AS content_description,
        l.code AS level_code, l.stage AS level_stage
      FROM episodes e
      JOIN contents c ON c.id = e.content_id
      JOIN levels l ON l.id = c.level_id
      WHERE e.id = ?
      LIMIT 1
      ''',
      <Object?>[episodeId],
    );
    if (rows.isEmpty) return null;

    final e = rows.first;
    // 内容下架时整集不可播（对齐后端 getEpisodeForPlay 的调用方判断）。
    if ((e['status'] as String?) != 'active') return null;
    if ((e['content_status'] as String?) != 'active') return null;

    final mediaUrl = (e['media_url'] as String?) ?? '';
    final epCover = (e['cover_url'] as String?) ?? '';
    final contentCover = (e['content_cover'] as String?) ?? '';

    return <String, Object?>{
      'id': e['id'],
      'episodeId': e['id'],
      'contentId': e['content_id'],
      'contentTitle': e['content_title'],
      'title': e['title'],
      'episodeNo': toInt(e['episode_no']),
      'durationSec': toInt(e['duration_sec']),
      'sort': toInt(e['sort']),
      'status': e['status'],
      'mediaUrl': mediaUrl,
      'mediaAvailable': mediaUrl.isNotEmpty,
      'coverUrl': _emptyTo(epCover, contentCover),
      'subtitleUrl': (e['subtitle_url'] as String?) ?? '',
      // 内容侧字段：type 是 video / audio，播放器据此分流。
      'mediaType': (e['media_type'] as String?) ?? 'video',
      'contentRole': e['content_role'],
      'language': e['content_language'],
      'category': e['content_category'],
      'levelId': toInt(e['content_level_id']),
      'levelCode': e['level_code'],
      'stage': e['level_stage'],
      'description': e['content_description'],
      'subtitles': await subtitles(episodeId),
    };
  }

  /// 某集的字幕轨。
  ///
  /// 对齐后端 `subtitleTracksFor()`：
  ///   * 按 `is_default` 倒序、创建时间升序
  ///   * 一条都没有但有 `episodes.subtitle_url` 时，兜底给一条「默认字幕」
  Future<List<Map<String, Object?>>> subtitles(String episodeId) async {
    final rows = await _db.query(
      'episode_subtitles',
      where: 'episode_id = ?',
      whereArgs: <Object?>[episodeId],
      orderBy: 'is_default DESC, created_at',
    );

    final tracks = rows
        .map(
          (r) => <String, Object?>{
            'id': r['id'],
            'episodeId': r['episode_id'],
            'lang': r['lang'],
            'label': _emptyTo(
              (r['label'] as String?) ?? '',
              ((r['lang'] as String?) ?? '').toUpperCase(),
            ),
            'url': r['url'],
            'isDefault': toBool(r['is_default']),
          },
        )
        .toList();

    if (tracks.isEmpty) {
      final epRows = await _db.query(
        'episodes',
        columns: <String>['subtitle_url'],
        where: 'id = ?',
        whereArgs: <Object?>[episodeId],
        limit: 1,
      );
      final legacy =
          epRows.isEmpty ? '' : (epRows.first['subtitle_url'] as String? ?? '');
      if (legacy.isNotEmpty) {
        tracks.add(<String, Object?>{
          'id': 'legacy_$episodeId',
          'episodeId': episodeId,
          'lang': 'zh',
          'label': '默认字幕',
          'url': legacy,
          'isDefault': true,
        });
      }
    }

    return tracks;
  }

  /* ------------------------------------------------------------------ */
  /* 官方排课                                                            */
  /* ------------------------------------------------------------------ */

  /// 某阶段第 [day] 天的官方排课（seq 升序）。
  ///
  /// 对齐 `official_schedule` 表：主键 `(level_id, day_no, seq)`。
  /// `episode_id` 可能为 NULL（导入时没匹配到剧集的排课行），
  /// 这时 `episodeId` 返回 null，`episodeName` 仍有值可展示。
  Future<List<Map<String, Object?>>> schedule(int levelId, int day) async {
    final rows = await _db.rawQuery(
      '''
      SELECT s.*,
        e.title AS ep_title, e.duration_sec AS ep_duration,
        e.cover_url AS ep_cover, e.media_url AS ep_media,
        c.id AS content_id, c.title AS content_title,
        c.type AS content_type, c.cover_url AS content_cover
      FROM official_schedule s
      LEFT JOIN episodes e ON e.id = s.episode_id
      LEFT JOIN contents c ON c.id = e.content_id
      WHERE s.level_id = ? AND s.day_no = ?
      ORDER BY s.seq
      ''',
      <Object?>[levelId, day],
    );

    return rows
        .map(
          (r) => <String, Object?>{
            'levelId': toInt(r['level_id']),
            'dayNo': toInt(r['day_no']),
            'seq': toInt(r['seq']),
            'episodeId': r['episode_id'],
            'episodeName': r['episode_name'],
            'series': r['series'],
            'season': r['season'],
            'totalMin': toInt(r['total_min']),
            // join 出来的展示信息（剧集没匹配上时这些是 null/0）。
            'title': r['ep_title'] ?? r['episode_name'],
            'durationSec': toInt(r['ep_duration']),
            'coverUrl': _emptyTo(
              (r['ep_cover'] as String?) ?? '',
              (r['content_cover'] as String?) ?? '',
            ),
            'mediaUrl': r['ep_media'],
            'contentId': r['content_id'],
            'contentTitle': r['content_title'],
            'contentType': r['content_type'],
          },
        )
        .toList(growable: false);
  }

  /// 活跃内容的类型计数，如 `{'video': 12, 'audio': 30}`。
  ///
  /// 首页的「动画 / 熏听」两个入口用它显示数量。
  Future<Map<String, int>> countByType() async {
    final rows = await _db.rawQuery(
      '''
      SELECT type, COUNT(1) AS n FROM contents
      WHERE status = 'active'
      GROUP BY type
      ''',
    );
    return <String, int>{
      for (final r in rows) (r['type'] as String? ?? ''): toInt(r['n']),
    };
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// row → 内容摘要（对齐后端 `contentSummary()` 的字段名）。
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
      // tags 在库里是逗号串，这里拆成数组（对齐后端 split(',')）。
      'tags': tags.isEmpty
          ? const <String>[]
          : tags.split(',').where((t) => t.isNotEmpty).toList(growable: false),
      'uValue': row['u_value'],
      'status': row['status'],
      'featured': toBool(row['featured']),
      'episodeCount': toInt(row['episode_count']),
      'createdAt': row['created_at'],
      'updatedAt': row['updated_at'],
    };
  }

  /// `value` 为空时用 [fallback]（对齐后端 `e.cover_url || row.cover_url`）。
  String _emptyTo(String value, String fallback) =>
      value.isEmpty ? fallback : value;

  /* ================================================================== */
  /* 管理端：内容增删改                                                    */
  /* ================================================================== */

  /// 管理端内容列表（不过滤 `status`，`all` 表示不筛）。
  ///
  /// 返回 `{overview, items}`：
  ///   * `overview` —— 顶部那几个数字（总内容 / 总节目 / 已下架）
  ///   * `items`    —— 内容摘要 + `episodeCount`
  Future<Map<String, dynamic>> adminList({
    String? q,
    String? status,
    String? type,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != null && status.isNotEmpty && status != 'all') {
      where.add('c.status = ?');
      args.add(status);
    }
    if (type != null && type.isNotEmpty && type != 'all') {
      where.add('c.type = ?');
      args.add(type);
    }
    final keyword = (q ?? '').trim();
    if (keyword.isNotEmpty) {
      where.add('(c.title LIKE ? OR c.subtitle LIKE ?)');
      args..add('%$keyword%')..add('%$keyword%');
    }
    final clause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final safeLimit = limit <= 0 ? 200 : (limit > 500 ? 500 : limit);

    final rows = await _db.rawQuery(
      '''
      SELECT c.*, l.code AS level_code, l.stage AS level_stage,
        (SELECT COUNT(1) FROM episodes e WHERE e.content_id = c.id) AS episode_count
      FROM contents c
      JOIN levels l ON l.id = c.level_id
      $clause
      ORDER BY c.created_at DESC, c.id
      LIMIT ?
      ''',
      <Object?>[...args, safeLimit],
    );

    final totals = await _db.rawQuery(
      '''
      SELECT COUNT(1) AS n,
        SUM(CASE WHEN status = 'active' THEN 1 ELSE 0 END) AS active,
        SUM(CASE WHEN status = 'archived' THEN 1 ELSE 0 END) AS archived
      FROM contents
      ''',
    );
    final epTotals = await _db.rawQuery('SELECT COUNT(1) AS n FROM episodes');
    final t = totals.isEmpty ? const <String, Object?>{} : totals.first;

    return <String, dynamic>{
      'overview': <String, dynamic>{
        'contents': toInt(t['n']),
        'activeContents': toInt(t['active']),
        'archivedContents': toInt(t['archived']),
        'episodes': epTotals.isEmpty ? 0 : toInt(epTotals.first['n']),
        'levels': (await _db.rawQuery('SELECT COUNT(1) AS n FROM levels')).isEmpty
            ? 0
            : toInt((await _db.rawQuery('SELECT COUNT(1) AS n FROM levels')).first['n']),
      },
      'items': rows.map(_summary).toList(growable: false),
    };
  }

  /// 管理端内容详情（含已下架的剧集）。找不到返回 null。
  Future<Map<String, dynamic>?> adminDetail(String contentId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, l.code AS level_code, l.stage AS level_stage,
        (SELECT COUNT(1) FROM episodes e WHERE e.content_id = c.id) AS episode_count
      FROM contents c
      JOIN levels l ON l.id = c.level_id
      WHERE c.id = ? LIMIT 1
      ''',
      <Object?>[contentId],
    );
    if (rows.isEmpty) return null;
    final detail = _summary(rows.first);

    // 管理端要看到已下架的剧集（后端用 includeArchived 的行为）。
    final epRows = await _db.query(
      'episodes',
      where: 'content_id = ?',
      whereArgs: <Object?>[contentId],
      orderBy: 'sort, episode_no',
    );
    detail['episodes'] = <Map<String, dynamic>>[
      for (final e in epRows)
        <String, dynamic>{
          'id': e['id'],
          'contentId': e['content_id'],
          'title': e['title'],
          'episodeNo': toInt(e['episode_no']),
          'durationSec': toInt(e['duration_sec']),
          'coverUrl': (e['cover_url'] as String?) ?? '',
          'mediaUrl': (e['media_url'] as String?) ?? '',
          'subtitleUrl': (e['subtitle_url'] as String?) ?? '',
          'mediaAvailable': ((e['media_url'] as String?) ?? '').isNotEmpty,
          'status': e['status'],
          'sort': toInt(e['sort']),
          'subtitles': <Map<String, dynamic>>[
            for (final s in await subtitles(e['id'] as String))
              Map<String, dynamic>.from(s),
          ],
        },
    ];
    return <String, dynamic>{'content': detail};
  }

  /// 新建内容。返回 `{'content': {...}}`。
  Future<Map<String, dynamic>> createContent(Map<String, dynamic> body) async {
    final now = nowIso();
    final id = localUid('ct');
    final row = _contentRow(id, body, now: now);
    await _db.insert('contents', row);
    return <String, dynamic>{
      'content': _summary(<String, Object?>{
        ...row,
        'level_code': await _levelCode(toInt(row['level_id'])),
        'episode_count': 0,
      }),
    };
  }

  /// 修改内容。不存在返回 null。
  Future<Map<String, dynamic>?> updateContent(
    String contentId,
    Map<String, dynamic> body,
  ) async {
    final existing = await _db.query(
      'contents',
      where: 'id = ?',
      whereArgs: <Object?>[contentId],
      limit: 1,
    );
    if (existing.isEmpty) return null;
    final row = _contentRow(contentId, body, now: nowIso(), previous: existing.first);
    row.remove('id');
    row.remove('created_at');
    await _db.update('contents', row, where: 'id = ?', whereArgs: <Object?>[contentId]);
    final fresh = await adminDetail(contentId);
    return fresh == null ? null : <String, dynamic>{'content': fresh['content']};
  }

  /// 下架内容（连同其剧集）。
  Future<void> archiveContent(String contentId) async {
    final now = nowIso();
    await _db.transaction((txn) async {
      await txn.update(
        'contents',
        <String, Object?>{'status': 'archived', 'updated_at': now},
        where: 'id = ?',
        whereArgs: <Object?>[contentId],
      );
      await txn.update(
        'episodes',
        <String, Object?>{'status': 'archived'},
        where: 'content_id = ?',
        whereArgs: <Object?>[contentId],
      );
    });
  }

  /* ------------------------------------------------------------------ */
  /* 管理端：剧集 / 字幕                                                  */
  /* ------------------------------------------------------------------ */

  /// 新增一集（外链或已落盘的文件路径）。返回 `{'episode': {...}}`。
  Future<Map<String, dynamic>> addEpisode(
    String contentId, {
    required String title,
    required String mediaUrl,
    int durationSec = 0,
    int? episodeNo,
    String coverUrl = '',
    int? introEndSec,
    int? outroStartSec,
    String status = 'active',
  }) async {
    final now = nowIso();
    final maxRows = await _db.rawQuery(
      'SELECT MAX(episode_no) AS n, MAX(sort) AS s FROM episodes WHERE content_id = ?',
      <Object?>[contentId],
    );
    final maxNo = maxRows.isEmpty ? 0 : toInt(maxRows.first['n']);
    final maxSort = maxRows.isEmpty ? 0 : toInt(maxRows.first['s']);
    final id = localUid('ep');
    final no = episodeNo ?? (maxNo + 1);
    final row = <String, Object?>{
      'id': id,
      'content_id': contentId,
      'title': title,
      'episode_no': no,
      'duration_sec': durationSec,
      'media_url': mediaUrl,
      'cover_url': coverUrl.isEmpty ? null : coverUrl,
      'subtitle_url': null,
      'sort': maxSort + 1,
      'status': status,
      'created_at': now,
    };
    await _db.insert('episodes', row);
    await _touchContent(contentId, now);
    return <String, dynamic>{
      'episode': <String, dynamic>{
        'id': id,
        'contentId': contentId,
        'title': title,
        'episodeNo': no,
        'durationSec': durationSec,
        'mediaUrl': mediaUrl,
        'coverUrl': coverUrl,
        'subtitleUrl': '',
        'mediaAvailable': mediaUrl.isNotEmpty,
        'sort': maxSort + 1,
        'status': status,
        // 单机 schema 没有片头/片尾列，保留字段以兼容 UI。
        'introEndSec': introEndSec ?? 0,
        'outroStartSec': outroStartSec ?? 0,
      },
    };
  }

  /// 修改剧集（标题 / 序号 / 时长 / 封面 / 字幕地址 / 状态）。
  Future<Map<String, dynamic>?> updateEpisode(
    String episodeId,
    Map<String, dynamic> body,
  ) async {
    final existing = await _db.query(
      'episodes',
      where: 'id = ?',
      whereArgs: <Object?>[episodeId],
      limit: 1,
    );
    if (existing.isEmpty) return null;

    final patch = <String, Object?>{};
    void put(String key, String column, Object? value) {
      if (!body.containsKey(key)) return;
      patch[column] = value;
    }

    put('title', 'title', '${body['title'] ?? ''}'.trim());
    put('episodeNo', 'episode_no', toInt(body['episodeNo']));
    put('durationSec', 'duration_sec', toInt(body['durationSec']));
    put('mediaUrl', 'media_url', '${body['mediaUrl'] ?? ''}'.trim());
    put('coverUrl', 'cover_url', '${body['coverUrl'] ?? ''}'.trim());
    put('subtitleUrl', 'subtitle_url', '${body['subtitleUrl'] ?? ''}'.trim());
    put('status', 'status', '${body['status'] ?? 'active'}');

    if (patch.isNotEmpty) {
      await _db.update('episodes', patch, where: 'id = ?', whereArgs: <Object?>[episodeId]);
    }
    final contentId = existing.first['content_id'] as String;
    await _touchContent(contentId, nowIso());

    final fresh = await adminDetail(contentId);
    if (fresh == null) return null;
    for (final e in fresh['content']['episodes'] as List) {
      final map = Map<String, dynamic>.from(e as Map);
      if (map['id'] == episodeId) return <String, dynamic>{'episode': map};
    }
    return null;
  }

  /// 下架剧集。
  Future<void> archiveEpisode(String episodeId) async {
    await _db.update(
      'episodes',
      <String, Object?>{'status': 'archived'},
      where: 'id = ?',
      whereArgs: <Object?>[episodeId],
    );
  }

  /// 新增一条字幕轨（地址指向已落盘的文件或远程 URL）。
  Future<Map<String, dynamic>> addSubtitle(
    String episodeId, {
    required String url,
    String lang = 'zh',
    String label = '',
    bool isDefault = false,
  }) async {
    final id = localUid('sub');
    await _db.transaction((txn) async {
      if (isDefault) {
        await txn.update(
          'episode_subtitles',
          <String, Object?>{'is_default': 0},
          where: 'episode_id = ?',
          whereArgs: <Object?>[episodeId],
        );
      }
      await txn.insert('episode_subtitles', <String, Object?>{
        'id': id,
        'episode_id': episodeId,
        'lang': lang,
        'label': label,
        'url': url,
        'is_default': isDefault ? 1 : 0,
        'created_at': nowIso(),
      });
    });
    return <String, dynamic>{'subtitles': await subtitles(episodeId)};
  }

  /// 删除一条字幕轨。
  Future<Map<String, dynamic>> deleteSubtitle(String subtitleId) async {
    final rows = await _db.query(
      'episode_subtitles',
      columns: <String>['episode_id'],
      where: 'id = ?',
      whereArgs: <Object?>[subtitleId],
      limit: 1,
    );
    await _db.delete('episode_subtitles', where: 'id = ?', whereArgs: <Object?>[subtitleId]);
    final episodeId = rows.isEmpty ? '' : (rows.first['episode_id'] as String? ?? '');
    return <String, dynamic>{
      'subtitles': episodeId.isEmpty
          ? const <Map<String, dynamic>>[]
          : await subtitles(episodeId),
    };
  }

  /* ------------------------------------------------------------------ */
  /* 管理端：文件落盘                                                      */
  /* ------------------------------------------------------------------ */

  /// 把一段字节写到孩子设备的媒体目录，返回可直接播放的绝对路径。
  ///
  /// 单机模式没有上传服务，所以「上传」= 写到本地 `media/` 目录。
  /// 目录由 [mediaRoot] 决定；不存在会自动创建。
  Future<String> saveBytes(String filename, List<int> bytes) async {
    final root = await mediaRoot();
    final safe = _safeName(filename);
    final name = '${localUid('f')}_$safe';
    final file = File('$root${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// 媒体根目录（`<appSupport>/media`），不存在就建。
  Future<String> mediaRoot() async {
    final base = await _appSupportDirectory();
    final dir = Directory('$base${Platform.pathSeparator}media');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  Future<Directory> _appSupportDirectory() async {
    // 不直接依赖 path_provider（测试环境没有插件），用临时目录下的固定子目录。
    final tmp = Directory.systemTemp;
    final dir = Directory('${tmp.path}${Platform.pathSeparator}kidsee');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 文件名清洗：去掉路径分隔符与怪字符，避免跳出媒体目录。
  String _safeName(String filename) {
    final base = filename.split(RegExp(r'[\\/]')).last;
    final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'file' : cleaned;
  }

  Future<String?> _levelCode(int levelId) async {
    final rows = await _db.query(
      'levels',
      columns: <String>['code'],
      where: 'id = ?',
      whereArgs: <Object?>[levelId],
      limit: 1,
    );
    return rows.isEmpty ? null : (rows.first['code'] as String?);
  }

  Future<void> _touchContent(String contentId, String now) async {
    await _db.update(
      'contents',
      <String, Object?>{'updated_at': now},
      where: 'id = ?',
      whereArgs: <Object?>[contentId],
    );
  }

  /// 取 int（缺失或非法时用 [fallback]）。
  int _intOr(Object? raw, int fallback) {
    if (raw == null) return fallback;
    if (raw is num) return raw.toInt();
    return int.tryParse('$raw'.trim()) ?? fallback;
  }

  /// 建行（新建 / 更新的公共部分）。字段缺省值与后端一致。
  Map<String, Object?> _contentRow(
    String id,
    Map<String, dynamic> body, {
    required String now,
    Map<String, Object?>? previous,
  }) {
    String str(String key, String fallback) {
      final value = '${body[key] ?? ''}'.trim();
      return value.isEmpty ? fallback : value;
    }

    final prevLevel = previous == null ? 1 : toInt(previous['level_id']);
    return <String, Object?>{
      'id': id,
      'type': str('type', 'video') == 'audio' ? 'audio' : 'video',
      'title': str('title', '未命名内容'),
      'subtitle': '${body['subtitle'] ?? ''}'.trim(),
      'description': '${body['description'] ?? ''}'.trim(),
      'cover_url': '${body['coverUrl'] ?? ''}'.trim(),
      'level_id': _intOr(body['levelId'], prevLevel == 0 ? 1 : prevLevel),
      'content_role': str('contentRole', 'core'),
      'age_min': _intOr(body['ageMin'], 2),
      'age_max': _intOr(body['ageMax'], 12),
      'language': str('language', 'zh'),
      'category': str('category', '启蒙'),
      'tags': '${body['tags'] ?? ''}'.trim(),
      'u_value': null,
      'status': str('status', 'draft'),
      'featured': toBool(body['featured']) ? 1 : 0,
      'created_at': previous?['created_at'] ?? now,
      'updated_at': now,
    };
  }
}
