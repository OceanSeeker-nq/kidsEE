import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sprout_family/local/manifest.dart';
import 'package:sprout_family/local/local_importer.dart';
import 'package:sprout_family/local/schema.dart';
import 'package:sprout_family/local/seed_skeleton.dart';

/// 本地导入器测试（用内存 SQLite，不依赖任何后端）。
///
/// 验证点与后端 `check-resources.mjs` 一致：
///   1. 导入后内容/剧集/词/排课都在
///   2. 幂等：重复导入不产生重复
///   3. 多阶段：不同 level 的内容各自归位
///   4. 按源删除：只删该源的内容
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> makeDb() async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: kSchemaVersion,
        onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
        onCreate: (d, v) async {
          for (final sql in kCreateStatements) {
            await d.execute(sql);
          }
          await seedSkeleton(d);
        },
      ),
    );
    return db;
  }

  final sampleManifest = '''
  {
    "version": 1,
    "name": "测试资源库",
    "baseUrl": "https://nas.local/ukids/",
    "contents": [
      {
        "id": "p1-part", "title": "系列X", "level": 1, "type": "video",
        "episodes": [
          {"title": "X P1E1", "video": "v/p1e1.mp4", "subtitle": "s/p1e1.srt"},
          {"title": "X P1E2", "video": "v/p1e2.mp4"}
        ]
      },
      {
        "id": "p4-part", "title": "系列Y", "level": "P4", "type": "audio",
        "episodes": [{"title": "Y P4E1", "video": "v/p4e1.mp3"}]
      }
    ],
    "words": [
      {"text": "four", "meaning": "四", "level": 1, "image": "w/four.png"},
      {"text": "eight", "meaning": "八", "level": 4}
    ],
    "schedule": [
      {"level": 1, "day": 1, "seq": 1, "episode": "X P1E1"},
      {"level": 1, "day": 1, "seq": 2, "episode": "X P1E2"},
      {"level": 4, "day": 1, "seq": 1, "episode": "Y P4E1"}
    ]
  }
  ''';

  group('骨架种子', () {
    test('24 个级别', () async {
      final db = await makeDb();
      final rows = await db.query('levels');
      expect(rows.length, 24);
      expect(rows.first['code'], 'P1');
      expect(rows.last['code'], 'P24');
      await db.close();
    });

    test('8 个徽章 + 7 个装饰', () async {
      final db = await makeDb();
      expect((await db.query('badges')).length, 8);
      expect((await db.query('decorations')).length, 7);
      await db.close();
    });
  });

  group('导入', () {
    test('基础导入：内容/剧集/词/排课都对', () async {
      final db = await makeDb();
      final parsed = parseManifest(sampleManifest);
      expect(parsed.ok, isTrue, reason: parsed.errors.join('; '));

      final stats = await LocalImporter(db).import(parsed.manifest!, sourceId: 'test');

      expect(stats.contents, 2);
      expect(stats.episodes, 3);
      expect(stats.words, 2);
      expect(stats.schedule, 3);
      expect(stats.subtitles, 1, reason: '只有 X P1E1 有字幕');

      // 内容入库
      final contents = await db.query('contents', orderBy: 'id');
      expect(contents.length, 2);

      // 级别正确
      final p1 = contents.firstWhere((c) => (c['id'] as String).contains('p1-part'));
      final p4 = contents.firstWhere((c) => (c['id'] as String).contains('p4-part'));
      expect(p1['level_id'], 1);
      expect(p4['level_id'], 4);
      expect(p4['type'], 'audio');

      // 剧集
      final eps = await db.query('episodes');
      expect(eps.length, 3);

      // 媒体地址拼对了
      final ep1 = eps.firstWhere((e) => e['title'] == 'X P1E1');
      expect(ep1['media_url'], 'https://nas.local/ukids/v/p1e1.mp4');
      expect(ep1['subtitle_url'], 'https://nas.local/ukids/s/p1e1.srt');

      // 词
      final words = await db.query('words');
      expect(words.length, 2);
      final four = words.firstWhere((w) => w['text'] == 'four');
      expect(four['image_url'], 'https://nas.local/ukids/w/four.png');

      // 词-阶段关系
      final wl = await db.query('word_levels');
      expect(wl.length, 2);

      // 排课
      final sched = await db.query('official_schedule');
      expect(sched.length, 3);
      expect(sched.every((s) => s['episode_id'] != null), isTrue,
          reason: '每条排课都应关联到剧集');

      await db.close();
    });

    test('幂等：重复导入不产生重复', () async {
      final db = await makeDb();
      final parsed = parseManifest(sampleManifest);
      final importer = LocalImporter(db);

      await importer.import(parsed.manifest!, sourceId: 'test');
      final after1 = {
        'contents': (await db.query('contents')).length,
        'episodes': (await db.query('episodes')).length,
        'words': (await db.query('words')).length,
        'schedule': (await db.query('official_schedule')).length,
      };

      await importer.import(parsed.manifest!, sourceId: 'test');
      final after2 = {
        'contents': (await db.query('contents')).length,
        'episodes': (await db.query('episodes')).length,
        'words': (await db.query('words')).length,
        'schedule': (await db.query('official_schedule')).length,
      };

      expect(after2, after1, reason: '重复导入应保持行数不变');
      await db.close();
    });

    test('同一集在多个阶段排课', () async {
      final db = await makeDb();
      final m = '''
      {"contents": [{"id": "c1", "title": "A", "episodes": [
        {"title": "Same Ep", "video": "a.mp4"}
      ]}],
       "schedule": [
         {"level": 1, "day": 1, "episode": "Same Ep"},
         {"level": 2, "day": 1, "episode": "Same Ep", "content": "c1"},
         {"level": 3, "day": 1, "episode": "Same Ep"}
       ]}
      ''';
      final parsed = parseManifest(m);
      expect(parsed.ok, isTrue, reason: parsed.errors.join('; '));

      final stats = await LocalImporter(db).import(parsed.manifest!, sourceId: 'test');
      expect(stats.schedule, 3, reason: '三条排课都应写入');

      // 三条指向同一个剧集
      final rows = await db.query('official_schedule');
      final ids = rows.map((r) => r['episode_id']).toSet();
      expect(ids.length, 1, reason: '都指向同一个 episode');

      await db.close();
    });

    test('按源删除只删该源的内容', () async {
      final db = await makeDb();
      final importer = LocalImporter(db);

      final m1 = parseManifest('''
        {"contents": [{"id": "a", "title": "源A内容", "episodes": [
          {"title": "A Ep", "video": "a.mp4"}
        ]}],
         "words": [{"text": "wordA"}]}
      ''');
      final m2 = parseManifest('''
        {"contents": [{"id": "b", "title": "源B内容", "episodes": [
          {"title": "B Ep", "video": "b.mp4"}
        ]}],
         "words": [{"text": "wordB"}]}
      ''');

      await importer.import(m1.manifest!, sourceId: 'srcA');
      await importer.import(m2.manifest!, sourceId: 'srcB');

      expect((await db.query('contents')).length, 2);
      expect((await db.query('words')).length, 2);

      final purged = await importer.purgeSource('srcA');
      expect(purged['episodes'], 1);
      expect(purged['words'], 1);

      final leftContents = await db.query('contents');
      expect(leftContents.length, 1);
      expect(leftContents.first['title'], '源B内容');

      final leftWords = await db.query('words');
      expect(leftWords.length, 1);
      expect(leftWords.first['text'], 'wordB');

      await db.close();
    });

    test('音频内容类型正确', () async {
      final db = await makeDb();
      final m = parseManifest('''
        {"contents": [{"id": "aud", "title": "睡前故事", "type": "audio", "level": 3,
          "episodes": [{"title": "故事一", "video": "s/1.mp3"}]}]}
      ''');
      await LocalImporter(db).import(m.manifest!, sourceId: 'test');

      final c = (await db.query('contents')).first;
      expect(c['type'], 'audio');

      final ep = (await db.query('episodes')).first;
      expect(ep['media_url'] as String, endsWith('.mp3'));

      await db.close();
    });
  });

  group('资源源管理', () {
    test('创建/列表/归档', () async {
      final db = await makeDb();
      final importer = LocalImporter(db);

      final src = await importer.createSource(
        name: '我的 NAS',
        url: 'https://nas.local/manifest.json',
        baseUrl: 'https://nas.local/ukids/',
      );
      expect(src['name'], '我的 NAS');

      expect((await importer.listSources()).length, 1);

      // 同步结果
      await importer.updateSourceSync(
        src['id'] as String,
        stats: const ImportStats(contents: 5, episodes: 10, words: 20),
      );
      final after = (await importer.listSources()).first;
      expect(after['content_count'], 5);
      expect(after['episode_count'], 10);
      expect(after['word_count'], 20);
      expect(after['last_synced_at'], isNotNull);

      // 归档后不再出现在列表
      await importer.archiveSource(src['id'] as String);
      expect((await importer.listSources()).length, 0);

      await db.close();
    });
  });
}
