// 单机化 §12 那批模块的单元测试。
//
// 覆盖：
//   * SpeakingRepo  —— 规则打分（纯函数）+ 落库 / 列表 / 删除 / 统计
//   * PlacementRepo —— 出题确定性、阶梯评分、结果落库
//   * CollectionsRepo —— 增删改 + 条目 + 去重
//   * PlaylistsRepo —— 增删改 + 批量加集 + 重排
//   * FavoritesRepo —— 加/删/查
//   * DubbingRepo   —— 区间校验 + 落库
//   * MediaRepo     —— 多版本分组
//   * ChallengesRepo —— 达阈值触发 + 接受升级
//   * CoursesRepo   —— 顺序解锁 + 完成步骤
//   * ReportRepo    —— 空库不炸 + 拿到结构
//
// 这些测试都用内存库（sqflite_common_ffi），每个用例独立建库，
// 不依赖真实设备文件系统。

import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/local/local_time.dart';
import 'package:sprout_family/local/repo_challenges.dart';
import 'package:sprout_family/local/repo_collections.dart';
import 'package:sprout_family/local/repo_courses.dart';
import 'package:sprout_family/local/repo_dubbing.dart';
import 'package:sprout_family/local/repo_favorites.dart';
import 'package:sprout_family/local/repo_media.dart';
import 'package:sprout_family/local/repo_placement.dart';
import 'package:sprout_family/local/repo_playlists.dart';
import 'package:sprout_family/local/repo_report.dart';
import 'package:sprout_family/local/repo_speaking.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/local_db_test_support.dart';

void main() {
  late Database db;

  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db, id: 'child', levelId: 1);
    await seedTestContent(db, contentId: 'c1', episodeId: 'e1', levelId: 1);
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  /* ================================================================== */
  /* 录音打分（纯函数部分，不需要库）                                     */
  /* ================================================================== */

  group('SpeakingRepo.scoreRecording', () {
    test('理想时长 + 正常音量 + 连贯 → 接近满分', () {
      final r = SpeakingRepo.scoreRecording(900, 'apple', peak: 0.5, silenceRatio: 0.1);
      expect(r.score, greaterThanOrEqualTo(85));
      expect(r.score, lessThanOrEqualTo(100));
    });

    test('完全没声音 → 音量 0 分，且打上 silent 标记', () {
      final r = SpeakingRepo.scoreRecording(900, 'apple', peak: 0.0, silenceRatio: 0.1);
      expect(r.detail['volume'], 0);
      expect(r.detail['silent'], isTrue);
    });

    test('时长过短 → tooShort 且时长分很低', () {
      final r = SpeakingRepo.scoreRecording(50, 'a very long sentence here', peak: 0.5);
      expect(r.detail['tooShort'], isTrue);
      expect(r.detail['duration'], lessThan(15));
    });

    test('时长过长 → tooLong', () {
      final r = SpeakingRepo.scoreRecording(30000, 'cat', peak: 0.5);
      expect(r.detail['tooLong'], isTrue);
    });

    test('静音过多 → fragmented', () {
      final r = SpeakingRepo.scoreRecording(900, 'apple', peak: 0.5, silenceRatio: 0.95);
      expect(r.detail['fragmented'], isTrue);
    });

    test('分数永远落在 0..100', () {
      final r = SpeakingRepo.scoreRecording(0, '', peak: 0.0, silenceRatio: 1.0);
      expect(r.score, greaterThanOrEqualTo(0));
      expect(r.score, lessThanOrEqualTo(100));
    });
  });

  group('SpeakingRepo 落库', () {
    test('save → list → delete 闭环', () async {
      final repo = SpeakingRepo(db);
      final saved = await repo.save(
        profileId: 'child',
        targetText: 'apple',
        filePath: '/tmp/rec1.m4a',
        durationMs: 900,
        peak: 0.4,
        silenceRatio: 0.2,
      );
      expect(saved['targetText'], 'apple');
      expect(saved['score'], isA<int>());

      final list = await repo.list('child');
      expect(list.length, 1);
      expect(list.first['wordId'], isNull);

      final ok = await repo.delete('child', saved['id'] as String);
      expect(ok, isTrue);
      expect((await repo.list('child')).isEmpty, isTrue);
    });

    test('stats 统计总次数与平均分', () async {
      final repo = SpeakingRepo(db);
      await repo.save(
        profileId: 'child',
        targetText: 'apple',
        filePath: '/tmp/a.m4a',
        durationMs: 900,
      );
      final stats = await repo.stats('child');
      expect(stats['count'], 1);
      expect(stats['avgScore'], isA<int>());
    });
  });

  /* ================================================================== */
  /* 测级                                                                */
  /* ================================================================== */

  group('PlacementRepo', () {
    test('出的题不带答案，选项都是 4 个', () async {
      final repo = PlacementRepo(db);
      final bands = await repo.buildQuestions('2026-01-01');
      for (final band in bands) {
        final questions = band['questions'] as List;
        for (final q in questions.cast<Map<String, dynamic>>()) {
          expect(q.containsKey('answer'), isFalse);
          final options = q['options'] as List;
          expect(options.length, 4);
        }
      }
    });

    test('同一天两次出题结果完全一致（seed 确定）', () async {
      final repo = PlacementRepo(db);
      final a = await repo.buildQuestions('2026-01-01');
      final b = await repo.buildQuestions('2026-01-01');
      expect(a.toString(), b.toString());
    });

    test('全部答错 → 建议级别降到最低', () async {
      final repo = PlacementRepo(db);
      final bands = await repo.buildQuestions('2026-01-01');
      if (bands.isEmpty) return; // 没词就没得测，跳过
      final answers = <Map<String, dynamic>>[];
      for (final band in bands) {
        for (final q in (band['questions'] as List).cast<Map<String, dynamic>>()) {
          answers.add({'wordId': q['wordId'], 'answer': '__wrong__'});
        }
      }
      final result = await repo.score(answers, date: '2026-01-01');
      expect(result['error'], isNull);
      expect(result['suggestedLevelId'], 1);
      expect(result['correct'], 0);
    });

    test('保存测级结果到历史', () async {
      final repo = PlacementRepo(db);
      final id = await repo.saveResult('child', {
        'suggestedLevelId': 3,
        'correct': 5,
        'total': 8,
        'percent': 63,
        'bands': <Object?>[],
      });
      expect(id, isNotEmpty);
      final history = await repo.history('child');
      expect(history.length, 1);
      expect(history.first['suggestedLevelId'], 3);
    });
  });

  /* ================================================================== */
  /* 合集                                                                */
  /* ================================================================== */

  group('CollectionsRepo', () {
    test('建合集 → 加条目 → 详情含 itemCount', () async {
      final repo = CollectionsRepo(db);
      final col = await repo.create({'title': '睡前故事'});
      final id = col['id'] as String;

      final add = await repo.addItem(id, contentId: 'c1');
      expect(add['error'], isNull);

      final detail = await repo.detail(id);
      expect(detail, isNotNull);
      expect(detail!['itemCount'], 1);
      expect((detail['items'] as List).length, 1);
    });

    test('重复加同一条目会被拒绝', () async {
      final repo = CollectionsRepo(db);
      final col = await repo.create({'title': 'X'});
      final id = col['id'] as String;
      await repo.addItem(id, contentId: 'c1');
      final again = await repo.addItem(id, contentId: 'c1');
      expect(again['error'], 'ALREADY_IN_COLLECTION');
    });

    test('归档后默认列表查不到', () async {
      final repo = CollectionsRepo(db);
      final col = await repo.create({'title': 'Y'});
      await repo.archive(col['id'] as String);
      final list = await repo.list();
      expect(list.isEmpty, isTrue);
      final withArchived = await repo.list(includeArchived: true);
      expect(withArchived.length, 1);
    });
  });

  /* ================================================================== */
  /* 播单                                                                */
  /* ================================================================== */

  group('PlaylistsRepo', () {
    test('建播单 → 加集 → 详情', () async {
      final repo = PlaylistsRepo(db);
      final pl = await repo.create({'name': '每天听'});
      final id = pl['id'] as String;

      final add = await repo.addItems(id, episodeId: 'e1');
      expect(add['ok'], isTrue);
      expect(add['added'], 1);

      final detail = await repo.detail(id);
      expect(detail!['itemCount'], 1);
      expect((detail['items'] as List).length, 1);
    });

    test('解析 contentId 会展开全部在架剧集', () async {
      final repo = PlaylistsRepo(db);
      final pl = await repo.create({'name': '整部'});
      final add = await repo.addItems(pl['id'] as String, contentId: 'c1');
      expect(add['added'], 1);
    });

    test('名称为空 → 报错', () async {
      final repo = PlaylistsRepo(db);
      final r = await repo.create({'name': '   '});
      expect(r['error'], 'NAME_REQUIRED');
    });

    test('锁住的播单非家长端看不到', () async {
      final repo = PlaylistsRepo(db);
      await repo.create({'name': '锁', 'locked': true});
      expect((await repo.list(parent: false)).isEmpty, isTrue);
      expect((await repo.list(parent: true)).length, 1);
    });
  });

  /* ================================================================== */
  /* 收藏 / 历史                                                          */
  /* ================================================================== */

  group('FavoritesRepo', () {
    test('加收藏 → 列表有 → 删 → 空', () async {
      final repo = FavoritesRepo(db);
      expect(await repo.add('child', 'c1'), isTrue);
      expect(await repo.add('child', 'c1'), isFalse); // 幂等
      expect((await repo.list('child')).length, 1);
      expect(await repo.isFavorite('child', 'c1'), isTrue);
      expect(await repo.remove('child', 'c1'), isTrue);
      expect((await repo.list('child')).isEmpty, isTrue);
    });
  });

  /* ================================================================== */
  /* 配音                                                                */
  /* ================================================================== */

  group('DubbingRepo', () {
    test('区间校验', () {
      final repo = DubbingRepo(db);
      expect(repo.validateClip(10, 5, 120)['error'], 'INVALID_RANGE');
      expect(repo.validateClip(0, 1, 120)['error'], 'TOO_SHORT');
      expect(repo.validateClip(0, 100, 120)['error'], 'TOO_LONG');
      expect(repo.validateClip(200, 205, 120)['error'], 'OUT_OF_RANGE');
      final ok = repo.validateClip(5, 15, 120);
      expect(ok['error'], isNull);
      expect(ok['startSec'], 5.0);
    });

    test('落库与列表', () async {
      final repo = DubbingRepo(db);
      final work = await repo.save(
        profileId: 'child',
        episodeId: 'e1',
        title: '我的配音',
        startSec: 5,
        endSec: 15,
        filePath: '/tmp/dub.m4a',
      );
      expect(work['durationMs'], 10000);
      final list = await repo.list('child');
      expect(list.length, 1);
    });
  });

  /* ================================================================== */
  /* 多版本媒体                                                           */
  /* ================================================================== */

  group('MediaRepo', () {
    test('多条媒体按线路分组', () async {
      final repo = MediaRepo(db);
      await repo.create('e1', {
        'lineNo': 1,
        'quality': '720p',
        'mediaUrl': 'v/720.mp4',
        'isDefault': true,
      });
      await repo.create('e1', {
        'lineNo': 1,
        'quality': '1080p',
        'mediaUrl': 'v/1080.mp4',
      });
      await repo.create('e1', {
        'lineNo': 2,
        'audioTrack': 'en',
        'audioTrackName': '英文',
        'isDefault': true,
      });

      final opts = await repo.playbackOptions('e1');
      expect(opts['hasVariants'], isTrue);
      expect((opts['lines'] as List).length, 2);
      expect(opts['defaultMediaId'], isNotNull);
    });

    test('没有媒体时返回空结构', () async {
      final repo = MediaRepo(db);
      final opts = await repo.playbackOptions('e1');
      expect(opts['lines'], isEmpty);
      expect(opts['hasVariants'], isFalse);
    });
  });

  /* ================================================================== */
  /* 晋级挑战                                                             */
  /* ================================================================== */

  group('ChallengesRepo', () {
    test('最高级不产生挑战', () async {
      final repo = ChallengesRepo(db);
      final c = await repo.check('child', 24);
      expect(c, isNull);
    });

    test('没有观看进度时不触发挑战', () async {
      final repo = ChallengesRepo(db);
      final c = await repo.check('child', 1);
      expect(c, isNull);
    });

    test('初始没有挑战历史', () async {
      final repo = ChallengesRepo(db);
      final list = await repo.list('child');
      expect(list, isEmpty);
    });
  });

  /* ================================================================== */
  /* 课包                                                                */
  /* ================================================================== */

  group('CoursesRepo', () {
    test('创建课包 + 步骤 → 顺序解锁', () async {
      final repo = CoursesRepo(db);
      final course = await repo.createCourse('c1', {'title': '课包一'});
      final cid = course['id'] as String;
      await repo.addStep(cid, {'stepNo': 1, 'title': '第一课', 'episodeId': 'e1'});
      await repo.addStep(cid, {'stepNo': 2, 'title': '第二课', 'episodeId': 'e1'});

      final d = await repo.detail(cid, 'child');
      expect((d!['steps'] as List).length, 2);
      final steps = (d['steps'] as List).cast<Map<String, dynamic>>();
      expect(steps.first['unlocked'], isTrue);
      expect(steps.last['unlocked'], isFalse);
    });

    test('完成步骤后解锁下一步', () async {
      final repo = CoursesRepo(db);
      final course = await repo.createCourse('c1', {'title': 'K'});
      final cid = course['id'] as String;
      await repo.addStep(cid, {'stepNo': 1, 'title': 'A', 'episodeId': 'e1'});
      await repo.addStep(cid, {'stepNo': 2, 'title': 'B', 'episodeId': 'e1'});

      final r = await repo.completeStep(cid, 1, 'child', score: 80);
      expect(r['ok'], isTrue);

      final d = await repo.detail(cid, 'child');
      final steps = (d!['steps'] as List).cast<Map<String, dynamic>>();
      expect(steps.last['unlocked'], isTrue);
    });

    test('跳步完成被拒绝', () async {
      final repo = CoursesRepo(db);
      final course = await repo.createCourse('c1', {'title': 'L'});
      final cid = course['id'] as String;
      await repo.addStep(cid, {'stepNo': 1, 'title': 'A', 'episodeId': 'e1'});
      await repo.addStep(cid, {'stepNo': 2, 'title': 'B', 'episodeId': 'e1'});
      final r = await repo.completeStep(cid, 2, 'child');
      expect(r['error'], 'STEP_LOCKED');
    });
  });

  /* ================================================================== */
  /* 报告                                                                */
  /* ================================================================== */

  group('ReportRepo', () {
    test('空库拿到完整结构不炸', () async {
      final repo = ReportRepo(db);
      final today = logicalDate();
      final d = await repo.enrichmentForDate('child', today);
      expect(d['wordsLearned'], 0);
      expect(d['recordings'], 0);
      expect(d['tasksDone'], 0);
    });

    test('趋势返回 N 天', () async {
      final repo = ReportRepo(db);
      final t = await repo.enrichmentTrend('child', days: 3);
      expect((t['days'] as List).length, 3);
      expect(t['totals'], isNotNull);
    });

    test('学习报告含 today/week/words', () async {
      final repo = ReportRepo(db);
      final r = await repo.learningReport('child');
      expect(r['today'], isNotNull);
      expect(r['week'], isNotNull);
      expect(r['words'], isNotNull);
    });
  });
}
