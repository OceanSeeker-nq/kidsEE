/// 剧集多版本媒体（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/media_variants.js`。
///
/// 一集可以挂多条媒体版本，用来表达三件事：
///   * **多音轨**：同一条视频带中文 / 英文音轨
///   * **清晰度**：同一集有 720p / 1080p
///   * **线路**：同一集有主线路 / 备用线路
///
/// **服务端只负责存与排序，不在播放时做决策** —— 这个边界在单机版
/// 同样保留：本文件只吐 [playbackOptions] 给播放器，选哪条是 UI 的事。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：只有一台设备，多余的租户条件去掉。
///   * 回收站就是 `status = 'archived'`（[delete] 是软删，对齐后端）。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 媒体版本数据访问层。
class MediaRepo {
  MediaRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 查询                                                                */
  /* ------------------------------------------------------------------ */

  /// 列出某集的全部**可用**媒体版本。
  ///
  /// 排序（对齐后端 `listForEpisode`）：
  ///   1. `is_default DESC` —— 默认版本永远排第一
  ///   2. `line_no`         —— 线路顺序（主线路在前）
  ///   3. `bitrate_kbps DESC` —— 同线路内高码率（高清晰度）在前
  ///
  /// 只返回 `status = 'active'`：已归档的版本不该出现在播放器里。
  Future<List<Map<String, dynamic>>> listForEpisode(String episodeId) async {
    final rows = await _db.query(
      'episode_media',
      where: "episode_id = ? AND status = 'active'",
      whereArgs: <Object?>[episodeId],
      orderBy: 'is_default DESC, line_no, bitrate_kbps DESC',
    );
    return rows.map(_serialize).toList(growable: false);
  }

  /// 把媒体版本整理成播放器需要的结构。
  ///
  /// 返回（对齐后端 `playbackOptions`）：
  ///   * `lines`：`[{no, name, qualities: [{id, quality, widthPx, heightPx,
  ///     bitrateKbps, audioTrack, isDefault}]}]`，按 `no` 升序
  ///   * `audioTracks`：`[{code, name}]`，按「首次出现顺序」去重
  ///     （**不能排序**：后端用的是 Map 的插入序，播放器会把排在
  ///     前面的版本所带的音轨当作首选）
  ///   * `defaultMediaId`：默认版本；没有标默认时退化成列表第一条
  ///   * `hasVariants`：是否多于一条（只有一条时 UI 不该弹「选线路」）
  ///
  /// 一集没有任何可用版本时返回全空结构（而不是 null），
  /// 这样 UI 不用写 `?.`，语义也更明确：「这集确实没有版本可选」。
  Future<Map<String, dynamic>> playbackOptions(String episodeId) async {
    final list = await listForEpisode(episodeId);
    if (list.isEmpty) {
      return <String, dynamic>{
        'lines': <Map<String, dynamic>>[],
        'audioTracks': <Map<String, dynamic>>[],
        'defaultMediaId': null,
        'hasVariants': false,
      };
    }

    // Dart 的 Map 字面量是插入有序的，正好复刻后端 `Map` 的分组语义：
    // 线路 / 音轨都按「在列表里第一次出现的顺序」排列。
    final lineMap = <int, Map<String, dynamic>>{};
    final trackMap = <String, String>{};

    for (final m in list) {
      final lineNo = toInt(m['lineNo']);
      final line = lineMap.putIfAbsent(
        lineNo,
        // 线路名缺省时按「线路 N」兜底，与后端的 `线路 ${m.lineNo}` 一致。
        () => <String, dynamic>{
          'no': lineNo,
          'name': _orElse(_text(m['lineName']), '线路 $lineNo'),
          'qualities': <Map<String, dynamic>>[],
        },
      );
      (line['qualities'] as List<Map<String, dynamic>>).add(
        <String, dynamic>{
          'id': m['id'],
          'quality': m['quality'],
          'widthPx': m['widthPx'],
          'heightPx': m['heightPx'],
          'bitrateKbps': m['bitrateKbps'],
          'audioTrack': m['audioTrack'],
          'isDefault': m['isDefault'],
        },
      );

      // 空音轨（'' / null）不进音轨列表：那是「不知道音轨」而不是一种音轨。
      final track = _text(m['audioTrack']);
      if (track.isNotEmpty) {
        // 音轨名缺省时用 code 兜底（后端是 `m.audioTrackName || m.audioTrack`）。
        trackMap.putIfAbsent(track, () => _orElse(_text(m['audioTrackName']), track));
      }
    }

    // `list` 已按 `is_default DESC` 排序，所以默认版本就在最前面；
    // 没有显式默认时后端也是拿 `list[0]` 兜底，行为一致。
    final def = list.firstWhere(
      (m) => toBool(m['isDefault']),
      orElse: () => list.first,
    );

    final lines = lineMap.values.toList()
      ..sort((a, b) => toInt(a['no']).compareTo(toInt(b['no'])));

    return <String, dynamic>{
      'lines': lines,
      'audioTracks': trackMap.entries
          .map((e) => <String, dynamic>{'code': e.key, 'name': e.value})
          .toList(growable: false),
      'defaultMediaId': def['id'],
      'hasVariants': list.length > 1,
    };
  }

  /// 取某条媒体记录（播放时按 id 解析真实地址）。
  ///
  /// **不**过滤 status：后端也是直接按 id 查。否则「正在播的这集被家长
  /// 归档」会让播放器突然拿不到地址而黑屏，体验上更像 bug 而不是规则。
  Future<Map<String, dynamic>?> get(String mediaId) async {
    final rows = await _db.query(
      'episode_media',
      where: 'id = ?',
      whereArgs: <Object?>[mediaId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _serialize(rows.first);
  }

  /* ------------------------------------------------------------------ */
  /* 管理端写入                                                          */
  /* ------------------------------------------------------------------ */

  /// 新建一条媒体版本。
  ///
  /// `isDefault == true` 时**先清掉同集其它默认**，再插入 —— 否则会出现
  /// 两条 `is_default = 1`，播放器的「优先选默认」就成了不确定的。
  /// 清零与插入必须在同一个事务里，不能出现「清完了没插进去」的空默认态。
  ///
  /// 字段缺省值对齐后端：`lineNo` → 1，`quality` → `'auto'`，
  /// 分辨率 / 码率 → 0，`status` 固定 `'active'`。
  Future<Map<String, dynamic>> create(
    String episodeId,
    Map<String, dynamic> body,
  ) async {
    final id = localUid('media');
    final now = nowIso();
    final isDefault = toBool(body['isDefault']);

    await _db.transaction((txn) async {
      if (isDefault) {
        await txn.update(
          'episode_media',
          <String, Object?>{'is_default': 0},
          where: 'episode_id = ?',
          whereArgs: <Object?>[episodeId],
        );
      }

      await txn.insert('episode_media', <String, Object?>{
        'id': id,
        'episode_id': episodeId,
        // `Number(body.lineNo) || 1`：0 / 空 / 非数字都当 1。
        'line_no': _orDefault(toInt(body['lineNo']), 1),
        'line_name': _text(body['lineName']).trim(),
        'quality': _orElse(_text(body['quality']).trim(), 'auto'),
        'width_px': toInt(body['widthPx']),
        'height_px': toInt(body['heightPx']),
        'bitrate_kbps': toInt(body['bitrateKbps']),
        'audio_track': _text(body['audioTrack']).trim(),
        'audio_track_name': _text(body['audioTrackName']).trim(),
        'media_path': _nullable(body['mediaPath']),
        'media_url': _nullable(body['mediaUrl']),
        'is_default': isDefault ? 1 : 0,
        'status': 'active',
        'created_at': now,
      });
    });

    // 插入成功后回读，保证返回结构与 [get] 完全一致。
    final created = await get(id);
    // 事务里刚建的行不可能查不到；这里的兜底只为保住非空返回类型。
    return created ??
        <String, dynamic>{
          'id': id,
          'episodeId': episodeId,
          'status': 'active',
        };
  }

  /// 局部更新一条媒体版本；不存在返回 null。
  ///
  /// 只有 body 里**出现过**的键才会被写（对齐后端用 `undefined` 判空），
  /// 所以传 `{'isDefault': false}` 能显式取消默认，不传则保持原样。
  ///
  /// `isDefault == true` 时同样先清同集其它默认 —— 顺序很重要：
  /// 必须在写自己那行之前清，否则会把自己也清掉。
  Future<Map<String, dynamic>?> update(
    String mediaId,
    Map<String, dynamic> body,
  ) async {
    final rows = await _db.query(
      'episode_media',
      where: 'id = ?',
      whereArgs: <Object?>[mediaId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final episodeId = rows.first['episode_id'] as String?;

    // 白名单：body 的驼峰键 → 表列名。不在表里的键一律忽略，
    // 防止调用方顺手塞进来的字段污染写入。
    const map = <String, String>{
      'lineNo': 'line_no',
      'lineName': 'line_name',
      'quality': 'quality',
      'widthPx': 'width_px',
      'heightPx': 'height_px',
      'bitrateKbps': 'bitrate_kbps',
      'audioTrack': 'audio_track',
      'audioTrackName': 'audio_track_name',
      'mediaPath': 'media_path',
      'mediaUrl': 'media_url',
      'status': 'status',
    };

    final values = <String, Object?>{};
    for (final entry in map.entries) {
      if (!body.containsKey(entry.key)) continue;
      values[entry.value] = body[entry.key];
    }
    if (body.containsKey('isDefault')) {
      values['is_default'] = toBool(body['isDefault']) ? 1 : 0;
    }

    // 没有任何可写字段时直接回当前行：免得白跑一次 UPDATE。
    if (values.isEmpty) return _serialize(rows.first);

    await _db.transaction((txn) async {
      if (toBool(body['isDefault']) && episodeId != null) {
        await txn.update(
          'episode_media',
          <String, Object?>{'is_default': 0},
          where: 'episode_id = ?',
          whereArgs: <Object?>[episodeId],
        );
      }
      await txn.update(
        'episode_media',
        values,
        where: 'id = ?',
        whereArgs: <Object?>[mediaId],
      );
    });

    return get(mediaId);
  }

  /// 归档一条媒体版本。返回是否有行被改动。
  ///
  /// **软删**（对齐后端 `deleteMedia`）：只把 `status` 置成 `'archived'`。
  /// 为什么不物理删 —— 观看记录 / 排课里可能还引用着这个媒体 id，
  /// 真删了这些地方就会出现「找不到的版本」。
  Future<bool> delete(String mediaId) async {
    final changed = await _db.update(
      'episode_media',
      <String, Object?>{'status': 'archived'},
      where: 'id = ?',
      whereArgs: <Object?>[mediaId],
    );
    return changed > 0;
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// row → 对外结构（对齐后端 `serializeMedia`）。
  ///
  /// `isDefault` 一定要转成 bool：SQLite 存的是 0/1，
  /// 直接在 Dart 里写 `if (m['isDefault'])` 会编译不过并且很难看出来。
  Map<String, dynamic> _serialize(Map<String, Object?> row) {
    return <String, dynamic>{
      'id': row['id'],
      'episodeId': row['episode_id'],
      'lineNo': toInt(row['line_no']),
      'lineName': row['line_name'],
      'quality': row['quality'],
      'widthPx': toInt(row['width_px']),
      'heightPx': toInt(row['height_px']),
      'bitrateKbps': toInt(row['bitrate_kbps']),
      'audioTrack': row['audio_track'],
      'audioTrackName': row['audio_track_name'],
      'mediaPath': row['media_path'],
      'mediaUrl': row['media_url'],
      'isDefault': toBool(row['is_default']),
      'status': row['status'],
    };
  }
}

/// 对齐 JS 的 `(n || fallback)`：0 也算「没给」。
int _orDefault(int value, int fallback) => value == 0 ? fallback : value;

/// 对齐 JS 的 `(s || fallback)`：空串也算「没给」。
String _orElse(String value, String fallback) =>
    value.isEmpty ? fallback : value;

/// 任何值 → 字符串（null → ''）。
String _text(Object? value) => value == null ? '' : value.toString();

/// 对齐后端的 `body.x || null`：空串也落成 null。
///
/// 这一条很关键：`media_url` 的空串和 null 在播放器里含义不同 ——
/// 空串会被当成「一个合法但为空的地址」去请求，null 才是「没有」。
String? _nullable(Object? value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}
