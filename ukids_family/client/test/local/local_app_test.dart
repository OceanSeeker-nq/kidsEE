import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/local/local_app.dart';
import 'package:sprout_family/local/local_mode.dart';
import 'package:sprout_family/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/local_db_test_support.dart';

/// [LocalApp] 聚合入口的适配层测试。
///
/// 重点验证「本地 Repo 的 Map」能被转换成「页面用的模型 / 后端 JSON 形状」，
/// 这部分是单机化里最容易出现字段不一致的地方。
void main() {
  late Database db;

  setUp(() async {
    db = await openTestLocalDb();
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  group('单机开关', () {
    test('kLocalMode 默认为 true', () {
      expect(kLocalMode, isTrue);
    });
  });

  group('级别', () {
    test('levels() 返回 P1–P24，且 code 走外部编码字段', () async {
      final app = await LocalApp.instance();
      final levels = await app.levels();
      expect(levels.length, 24);
      expect(levels.first.code, 'P1');
      expect(levels.first.name, '声音萌芽');
      // 模型里的 `title` 依赖 code，能拼出来说明适配成功。
      expect(levels.first.title, 'P1 · 声音萌芽');
    });

    test('level(id) 单个查询与列表一致', () async {
      final app = await LocalApp.instance();
      final level = await app.level(5);
      expect(level, isNotNull);
      expect(level!.code, 'P5');
      expect(level.name, '快乐日常');
    });
  });

  group('内容库适配', () {
    setUp(() async {
      await seedTestContent(db, contentId: 'c_video', episodeId: 'e_v1');
      await seedTestContent(
        db,
        contentId: 'c_audio',
        episodeId: 'e_a1',
        type: 'audio',
      );
    });

    test('contentList 的 items 能直接构造 ContentItem', () async {
      final app = await LocalApp.instance();
      final data = await app.contentList(levelId: 5);
      final items = (data['items'] as List)
          .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      expect(items.length, 2);
      // 后端才有的字段在本地被补上了默认值，模型不会因为缺字段抛异常。
      expect(items.every((c) => c.favorite == false), isTrue);
      expect(items.every((c) => c.viewCount == 0), isTrue);
      expect(items.every((c) => c.seasonCount >= 1), isTrue);
    });

    test('form 是本地推导出来的（音频 → audio_album）', () async {
      final app = await LocalApp.instance();
      final data = await app.contentList(type: 'audio');
      final items = (data['items'] as List)
          .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(items, isNotEmpty);
      expect(items.first.form, 'audio_album');
      expect(items.first.isAudioAlbum, isTrue);
    });

    test('favorite 筛选返回空（本地没有内容收藏表）', () async {
      final app = await LocalApp.instance();
      final data = await app.contentList(favorite: true);
      expect((data['items'] as List), isEmpty);
      expect(data['hasMore'], isFalse);
    });

    test('contentDetail 带出剧集', () async {
      final app = await LocalApp.instance();
      final detail = await app.contentDetail('c_video');
      expect(detail, isNotNull);
      final content = ContentItem.fromJson(Map<String, dynamic>.from(detail!));
      expect(content.episodes.length, 1);
      expect(content.episodes.first.id, 'e_v1');
    });

    test('hasMore 按 limit+1 的探测逻辑判断', () async {
      final app = await LocalApp.instance();
      final first = await app.contentList(limit: 1);
      expect((first['items'] as List).length, 1);
      expect(first['hasMore'], isTrue);

      final all = await app.contentList(limit: 10);
      expect(all['hasMore'], isFalse);
    });

    test('categories() 返回分类与条数', () async {
      final app = await LocalApp.instance();
      final data = await app.categories();
      final items = data['items'] as List;
      expect(items, isNotEmpty);
      final video = items.firstWhere((e) => (e as Map)['type'] == 'video');
      expect(video['category'], '动画');
      expect(video['count'], 1);
    });
  });

  group('词句库适配', () {
    setUp(() async {
      await seedTestProfile(db);
      await seedTestWords(db, count: 6);
    });

    test('wordList 的 items 能直接构造 WordItem（进度字段齐全）', () async {
      final app = await LocalApp.instance();
      final data = await app.wordList(profileId: 'child_duoduo');
      final items = (data['items'] as List)
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      expect(items.length, 6);
      final apple = items.firstWhere((w) => w.text == 'apple');
      // 还没学过：seenCount 0、未掌握、未收藏。
      expect(apple.seenCount, 0);
      expect(apple.mastered, isFalse);
      expect(apple.favorite, isFalse);
      expect(apple.isNew, isTrue);
    });

    test('reviewWord 推进间隔重复，并体现在 wordDetail 上', () async {
      final app = await LocalApp.instance();
      final before = await app.wordDetail('child_duoduo', 'w_0');
      expect(before, isNotNull);
      expect(before!['reviewStage'], 0);

      final result = await app.reviewWord('child_duoduo', 'w_0', correct: true);
      expect(result['reviewStage'], 1);
      expect(result['correctCount'], 1);
      expect(result['seenCount'], 1);
      expect(result['nextReviewDate'], isNotNull);

      final after = await app.wordDetail('child_duoduo', 'w_0');
      expect(after!['reviewStage'], 1);
    });

    test('favoriteWord 幂等，并出现在 favorite 筛选里', () async {
      final app = await LocalApp.instance();
      await app.favoriteWord('child_duoduo', 'w_1', favorite: true);
      await app.favoriteWord('child_duoduo', 'w_1', favorite: true);

      final favs = await app.wordList(
        profileId: 'child_duoduo',
        favorite: true,
      );
      final items = (favs['items'] as List)
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(items.length, 1);
      expect(items.first.id, 'w_1');
      expect(items.first.favorite, isTrue);
    });

    test('wordStats 返回 total / mastered / learning / due', () async {
      final app = await LocalApp.instance();
      final stats = await app.wordStats('child_duoduo', 5);
      expect(stats['total'], 6);
      expect(stats['mastered'], 0);
      expect(stats['learning'], 0);
      expect(stats['due'], 0);
    });

    test('wordHarvest 今日收获（刚复习过的词会出现）', () async {
      final app = await LocalApp.instance();
      await app.reviewWord('child_duoduo', 'w_2', correct: true);
      final harvest = await app.wordHarvest('child_duoduo');
      final items = (harvest['items'] as List)
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(items.map((w) => w.id), contains('w_2'));
    });

    test('levelMax 只保留该级别以下的词', () async {
      await seedTestWords(db, levelId: 9, count: 2);
      final app = await LocalApp.instance();
      final data = await app.wordList(profileId: 'child_duoduo', levelMax: 5);
      final items = (data['items'] as List)
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(items.every((w) => w.levelId <= 5), isTrue);
    });
  });

  group('计划 / 播放', () {
    setUp(() async {
      await seedTestProfile(db);
      await seedTestContent(db);
      // 「听」环节需要一条音频内容，否则计划里只会生成看 / 练 / 说。
      await seedTestContent(
        db,
        contentId: 'c_audio_plan',
        episodeId: 'e_audio_plan',
        type: 'audio',
      );
      await seedTestWords(db, count: 6);
    });

    test('todayPlan 生成四个环节并带出任务', () async {
      final app = await LocalApp.instance();
      final plan = await app.todayPlan(5, 'child_duoduo', '2026-11-24');
      final parsed = DailyPlan.fromJson(Map<String, dynamic>.from(plan));

      expect(parsed.date, '2026-11-24');
      final kinds = parsed.tasks.map((t) => t.taskKind).toSet();
      // 看 / 听 / 练 必做，说 选做。
      expect(kinds, contains('watch'));
      expect(kinds, contains('listen'));
      expect(kinds, contains('word'));
    });

    test('todayPlan 幂等：同一天调用两次任务数不变', () async {
      final app = await LocalApp.instance();
      final a = await app.todayPlan(5, 'child_duoduo', '2026-11-24');
      final b = await app.todayPlan(5, 'child_duoduo', '2026-11-24');
      expect((b['tasks'] as List).length, (a['tasks'] as List).length);
      expect(b['id'], a['id']);
    });

    test('planOf 只读不生成', () async {
      final app = await LocalApp.instance();
      final missing = await app.planOf('child_duoduo', '2026-01-01');
      expect(missing, isNull);
    });

    test('authorizePlay 返回播放器需要的全部字段', () async {
      final app = await LocalApp.instance();
      final data = await app.authorizePlay('child_duoduo', 'ep_demo_1');

      expect(data['sessionId'], isNotNull);
      expect(data['mediaUrl'], 'v/1.mp4');
      expect(data['mediaType'], 'video');
      expect(data['resumePositionSec'], 0);
      expect(data['quota'], isNotNull);
      // episode 里要带 subtitles / pointWords 两个数组。
      final episode = Map<String, dynamic>.from(data['episode'] as Map);
      expect(episode['subtitles'], isA<List>());
      expect(episode['pointWords'], isA<List>());
      // Episode 能被模型解析（播放页就是这么用的）。
      expect(Episode.fromJson(episode).id, 'ep_demo_1');
    });

    test('authorizePlay 在剧集不存在时抛 LocalPlayException', () async {
      final app = await LocalApp.instance();
      expect(
        () => app.authorizePlay('child_duoduo', 'ep_not_exist'),
        throwsA(isA<LocalPlayException>()),
      );
    });

    test('homeQuota 返回 video / audio 两份配额', () async {
      final app = await LocalApp.instance();
      final quota = await app.plans.homeQuota('child_duoduo');
      expect(quota['video'], isA<Map>());
      expect(quota['audio'], isA<Map>());
      final video = Quota.fromJson(Map<String, dynamic>.from(quota['video'] as Map));
      expect(video.mediaType, 'video');
      expect(video.unlimited, isFalse);
    });
  });

  group('历史 / 收藏', () {
    setUp(() async {
      await seedTestProfile(db);
      await seedTestContent(db);
    });

    test('播放后 history 有记录，删除后清空', () async {
      final app = await LocalApp.instance();
      final auth = await app.authorizePlay('child_duoduo', 'ep_demo_1');
      final sessionId = auth['sessionId'] as String;
      await app.plans.heartbeat(sessionId, positionSec: 30, seq: 1);

      final history = await app.history('child_duoduo');
      final items = (history['items'] as List)
          .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(items, isNotEmpty);
      expect(items.first.episodeId, 'ep_demo_1');

      await app.deleteHistoryItem('child_duoduo', 'ep_demo_1');
      final after = await app.history('child_duoduo');
      expect((after['items'] as List), isEmpty);
    });

    test('favoriteContents 恒为空（本地无内容收藏表）', () async {
      final app = await LocalApp.instance();
      final data = await app.favoriteContents('child_duoduo');
      expect((data['items'] as List), isEmpty);
    });
  });

  group('成长', () {
    setUp(() async {
      await seedTestProfile(db);
    });

    test('growth.house 返回树等级 / 经验 / 币', () async {
      final app = await LocalApp.instance();
      final house = await app.growth.house('child_duoduo');
      expect(house['treeLevel'], 1);
      expect(house['coins'], 0);
      expect(house['maxLevel'], 20);
    });

    test('growth.badges 返回内置徽章（全部未获得）', () async {
      final app = await LocalApp.instance();
      final badges = await app.growth.badges('child_duoduo');
      expect(badges.length, 8);
      expect(
        badges.every((b) => b['earned'] == false || b['earned'] == 0),
        isTrue,
      );
    });

    test('growth.decorations 返回扭蛋池', () async {
      final app = await LocalApp.instance();
      final decos = await app.growth.decorations();
      expect(decos.length, 7);
      expect(
        decos.every((d) => d['owned'] == false || d['owned'] == 0),
        isTrue,
      );
    });
  });

  group('家长解锁', () {
    setUp(() async {
      await seedTestProfile(db);
      await seedTestContent(db);
    });

    test('unlockSession 把已用时长减回去', () async {
      final app = await LocalApp.instance();
      // 先记一段视频用量。
      final auth = await app.authorizePlay('child_duoduo', 'ep_demo_1');
      await app.plans.heartbeat(
        auth['sessionId'] as String,
        positionSec: 20,
        seq: 1,
      );
      final quota = await app.plans.homeQuota('child_duoduo');
      final before =
          Quota.fromJson(Map<String, dynamic>.from(quota['video'] as Map));
      expect(before.usedSec, greaterThan(0));

      final unlocked = await app.unlockSession(
        profileId: 'child_duoduo',
        mediaType: 'video',
        minutes: 15,
      );
      final after =
          Quota.fromJson(Map<String, dynamic>.from(unlocked['quota'] as Map));
      expect(after.usedSec, lessThan(before.usedSec));
    });
  });
}
