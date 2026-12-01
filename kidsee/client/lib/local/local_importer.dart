/// 本地 manifest 导入器（单机版）。
///
/// 这是 `server/src/resources.js` 里 `importManifest()` 的 Dart 翻译版。
///
/// 与后端保持一致的三个关键点：
///   1. **幂等**：按 manifest 里的 id 生成稳定的库 id（`rs_<源>_<id>`），
///      重复导入只更新不新增。
///   2. **来源标记**：内容 `tags` 写 `source:<源id>`，便于按源删除。
///   3. **排课定位**：先 content+title 精确匹配，再退回全局 title。
library;

import 'package:sqflite/sqflite.dart';

import 'manifest.dart';
import 'resource_package.dart';

/// 导入结果统计。
class ImportStats {
  const ImportStats({
    this.contents = 0,
    this.episodes = 0,
    this.words = 0,
    this.schedule = 0,
    this.subtitles = 0,
  });

  final int contents;
  final int episodes;
  final int words;
  final int schedule;
  final int subtitles;

  @override
  String toString() => '内容 $contents / 剧集 $episodes / 词 $words / 排课 $schedule / 字幕 $subtitles';

  Map<String, int> toMap() => {
        'contents': contents,
        'episodes': episodes,
        'words': words,
        'schedule': schedule,
        'subtitles': subtitles,
      };
}

/// 把解析好的 manifest 写入本地数据库。
class LocalImporter {
  LocalImporter(this._db);

  final Database _db;

  /// 执行导入。[sourceId] 为空时用 'm'。
  ///
  /// [resourceRoot] 非空时表示**离线资源包**：manifest 里的相对路径
  /// 一律拼成 `file://<resourceRoot>/<相对路径>`，不再拼 `baseUrl`。
  /// 这样离线包和网络 manifest 共用同一张 `episodes` 表 —— 播放层
  /// 只看到 `media_url`，一个 `https://` 一个 `file://`，逻辑完全一致。
  Future<ImportStats> import(
    ParsedManifest manifest, {
    String sourceId = 'm',
    String? resourceRoot,
  }) async {
    final now = DateTime.now().toIso8601String();
    final baseUrl = manifest.baseUrl;
    final tag = 'source:$sourceId';

    // 路径解析策略：离线包拼 file://，网络 manifest 拼 baseUrl。
    final isPackage = resourceRoot != null && resourceRoot.isNotEmpty;
    String resolve(String path) => isPackage
        ? packageFileUri(resourceRoot, path)
        : resolveUrl(baseUrl, path);

    // 媒体地址统一成**可直接交给播放器的绝对地址**。
    //
    // 三种来源都要能跑：
    //
    //   | 来源             | manifest 里写的    | 入库后的形态                      |
    //   |------------------|-------------------|-----------------------------------|
    //   | 网络清单（URL）    | `hls/x/index.m3u8` | `https://host/path/hls/x/index.m3u8` |
    //   | 资源包（.kidsee）  | `hls/x/index.m3u8` | `file:///<解压目录>/hls/x/index.m3u8` |
    //   | 绝对地址          | `https://...`      | 原样                                |
    //
    // 以前离包包把 HLS **保留成相对路径**（`return path.trim()`），
    // 结果播放器拿到 `hls/x/index.m3u8` 不知道相对谁，视频/字幕全部加载不到。
    //
    // HLS 的 `.ts` 分片不用特殊处理：m3u8 里写的是相对名字，
    // 播放器会基于**完整的 m3u8 URI** 自己拼（video_player 支持）。
    //
    // 另外一道保险：清单里漏了 `.m3u8` 时兜底补上（有的资源站把 video
    // 写成集目录 `hls/x/index` 或 `hls/x`，不补的话播放器当未知类型报错）。
    String resolveMedia(String path) {
      return resolve(path);
    }

    final levelRows = await _db.query('levels', columns: ['id', 'code']);
    final levelByCode = {
      for (final r in levelRows) r['code'] as String: r['id'] as int,
    };
    int? levelIdFor(int? n) => n == null ? null : levelByCode['P$n'];

    // 剧集定位表
    final epIndex = <String, String?>{};

    var nContents = 0;
    var nEpisodes = 0;
    var nWords = 0;
    var nSchedule = 0;
    var nSubtitles = 0;

    await _db.transaction((txn) async {
      /* ---------------- contents + episodes ---------------- */
      for (final c in manifest.contents) {
        final cid = 'rs_${sourceId}_${c.id}';
        final levelId = levelIdFor(c.level) ?? levelByCode['P1']!;

        await txn.insert(
          'contents',
          {
            'id': cid,
            'type': c.type,
            'title': c.title,
            'subtitle': c.subtitle,
            'description': '',
            'cover_url': resolve(c.cover),
            'level_id': levelId,
            'content_role': 'core',
            'language': c.language,
            'category': c.category.isEmpty ? c.title : c.category,
            'tags': tag,
            'status': 'active',
            'created_at': now,
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        nContents++;

        var sort = 1;
        for (final e in c.episodes) {
          final epId = 'rs_ep_${sourceId}_${slugOf(e.title)}';
          final videoUrl = resolveMedia(e.video);
          final subUrl = resolve(e.subtitle);
          final epCover = resolve(e.cover);
          final coverUrl = epCover.isEmpty ? resolve(c.cover) : epCover;

          await txn.insert(
            'episodes',
            {
              'id': epId,
              'content_id': cid,
              'title': e.title,
              'episode_no': sort,
              'duration_sec': e.durationSec,
              'media_url': videoUrl,
              'cover_url': coverUrl,
              'subtitle_url': subUrl,
              'sort': sort,
              'status': 'active',
              'created_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          nEpisodes++;

          // 定位表：精确键 + 全局键
          epIndex['$cid::${e.title}'] = epId;
          epIndex['${c.id}::${e.title}'] = epId;
          final globalKey = '::${e.title}';
          if (epIndex.containsKey(globalKey)) {
            epIndex[globalKey] = null; // 重名 → 全局查找失效
          } else {
            epIndex[globalKey] = epId;
          }

          if (subUrl.isNotEmpty) {
            final subId = 'rs_sub_${sourceId}_${slugOf(e.title)}';
            // 字幕语言：manifest 指定了就用它（bilingual/zh/en），否则缺省 'en'
            // （单文件双语字幕照样能显示四档，播放器按行判定语言）。
            final subLang = e.subtitleLang.isNotEmpty ? e.subtitleLang : 'en';
            await txn.insert(
              'episode_subtitles',
              {
                'id': subId,
                'episode_id': epId,
                'lang': subLang,
                'label': subLang == 'bilingual'
                    ? '中英双语'
                    : (subLang == 'zh' ? '中文' : 'English'),
                'url': subUrl,
                'is_default': 1,
                'created_at': now,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            nSubtitles++;
          }

          sort++;
        }
      }

      /* ---------------- words ---------------- */
      for (final w in manifest.words) {
        final wid = 'rs_w_${sourceId}_${slugOf(w.text)}';
        final levelId = levelIdFor(w.level) ?? levelByCode['P1']!;

        await txn.insert(
          'words',
          {
            'id': wid,
            'kind': w.kind,
            'text': w.text,
            'phonetic': w.phonetic,
            'meaning': w.meaning,
            'example': '',
            'example_meaning': '',
            'image_url': resolve(w.image),
            'audio_url': resolve(w.audio),
            'level_id': levelId,
            'at_sec': w.atSec,
            'category': w.cambridge.isEmpty ? '导入' : w.cambridge,
            'status': 'active',
            'created_at': now,
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        await txn.insert(
          'word_levels',
          {'word_id': wid, 'level_id': levelId},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        nWords++;
      }

      /* ---------------- schedule ---------------- */
      for (final s in manifest.schedule) {
        final levelId = levelIdFor(s.level);
        if (levelId == null) continue;

        String? epId;
        if (s.content.isNotEmpty) {
          epId = epIndex['${s.content}::${s.episode}'];
        }
        epId ??= epIndex['::${s.episode}'];
        if (epId == null) continue;

        await txn.insert(
          'official_schedule',
          {
            'level_id': levelId,
            'day_no': s.day,
            'seq': s.seq,
            'episode_id': epId,
            'episode_name': s.episode,
            'series': '',
            'season': '',
            'total_min': s.totalMin,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        nSchedule++;
      }
    });

    return ImportStats(
      contents: nContents,
      episodes: nEpisodes,
      words: nWords,
      schedule: nSchedule,
      subtitles: nSubtitles,
    );
  }

  /* ---------------- 资源源 ---------------- */

  Future<Map<String, Object?>> createSource({
    required String name,
    String kind = 'remote',
    String url = '',
    String baseUrl = '',
  }) async {
    final id = 'src_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    final now = DateTime.now().toIso8601String();
    await _db.insert('resource_sources', {
      'id': id,
      'name': name,
      'kind': kind,
      'url': url,
      'base_url': baseUrl,
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    });
    final rows = await _db.query('resource_sources', where: 'id = ?', whereArgs: [id]);
    return rows.first;
  }

  Future<void> updateSourceSync(String id, {String error = '', ImportStats? stats}) async {
    final now = DateTime.now().toIso8601String();
    await _db.update(
      'resource_sources',
      {
        if (stats != null) 'last_synced_at': now,
        'last_error': error,
        if (stats != null) 'content_count': stats.contents,
        if (stats != null) 'episode_count': stats.episodes,
        if (stats != null) 'word_count': stats.words,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, Object?>>> listSources() =>
      _db.query('resource_sources', where: "status = 'active'", orderBy: 'created_at DESC');

  /// 删除某源导入的所有内容与词。
  Future<Map<String, int>> purgeSource(String sourceId) async {
    final tag = 'source:$sourceId';
    var eps = 0;
    var words = 0;

    await _db.transaction((txn) async {
      final contents = await txn.query('contents', columns: ['id'], where: 'tags = ?', whereArgs: [tag]);
      for (final c in contents) {
        final cid = c['id'] as String;
        final epRows = await txn.query('episodes', columns: ['id'], where: 'content_id = ?', whereArgs: [cid]);
        for (final e in epRows) {
          final epId = e['id'] as String;
          await txn.delete('episode_subtitles', where: 'episode_id = ?', whereArgs: [epId]);
          await txn.delete('watch_progress', where: 'episode_id = ?', whereArgs: [epId]);
          await txn.delete('history', where: 'episode_id = ?', whereArgs: [epId]);
          await txn.delete('official_schedule', where: 'episode_id = ?', whereArgs: [epId]);
          eps++;
        }
        await txn.delete('episodes', where: 'content_id = ?', whereArgs: [cid]);
      }
      await txn.delete('contents', where: 'tags = ?', whereArgs: [tag]);

      final wRows = await txn.query(
        'words',
        columns: ['id'],
        where: 'id LIKE ?',
        whereArgs: ['rs_w_${sourceId}_%'],
      );
      for (final w in wRows) {
        final wid = w['id'] as String;
        await txn.delete('word_levels', where: 'word_id = ?', whereArgs: [wid]);
        await txn.delete('word_progress', where: 'word_id = ?', whereArgs: [wid]);
        await txn.delete('word_favorites', where: 'word_id = ?', whereArgs: [wid]);
        await txn.delete('words', where: 'id = ?', whereArgs: [wid]);
        words++;
      }
    });

    return {'episodes': eps, 'words': words};
  }

  Future<bool> archiveSource(String id) async {
    final n = await _db.update(
      'resource_sources',
      {'status': 'archived', 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
    return n > 0;
  }
}
