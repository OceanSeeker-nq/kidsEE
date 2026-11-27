import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kidsee/local/local_time.dart';
import 'package:kidsee/local/repo_challenges.dart';
import 'package:kidsee/local/repo_content.dart';
import 'package:kidsee/local/repo_growth.dart';
import 'package:kidsee/local/repo_plan.dart';
import 'package:kidsee/local/repo_words.dart';
import 'package:kidsee/local/schema.dart';
import 'package:kidsee/local/seed_skeleton.dart';

/// 本地数据访问层测试（内存 SQLite，不依赖设备/后端）。
///
/// 重点覆盖与后端业务规则一一对应的部分：
///   * 词库：多对多阶段筛选、到期筛选、间隔重复推进
///   * 成长：币的「同日 + 同 refId」去重、扭蛋退款、自动徽章
///   * 计划：计划生成、任务完成、配额与禁播时段
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;

  setUp(() async {
    db = await databaseFactory.openDatabase(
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
    await _seedFixtures(db);
  });

  tearDown(() async {
    await db.close();
  });

  /* ---------------- 词库 ---------------- */

  group('WordRepo', () {
    test('按 word_levels 多对多筛选级别（不只看 words.level_id）', () async {
      final repo = WordRepo(db);
      // w_cross 的 level_id 是 1，但也挂在 P2(level_id=2) 上。
      final level2 = await repo.list(levelId: 2);
      expect(level2.map((w) => w.id), contains('w_cross'));
      // w_p1 只属于 P1。
      expect(level2.map((w) => w.id), isNot(contains('w_p1')));
    });

    test('dueOnly 只返回 next_review_date <= 今天 的词', () async {
      final repo = WordRepo(db);
      final due = await repo.list(
        profileId: 'p1',
        dueOnly: true,
      );
      // 夹具里 w_due 是昨天到期，w_future 是明天到期。
      expect(due.map((w) => w.id), contains('w_due'));
      expect(due.map((w) => w.id), isNot(contains('w_future')));
    });

    test('review 首次答对 → stage 1 / correct 1 / 下次复习 = 1 天后', () async {
      final repo = WordRepo(db);
      final result = await repo.review(
        profileId: 'p1',
        wordId: 'w_p1',
        correct: true,
      );
      expect(result.reviewStage, 1);
      expect(result.correctCount, 1);
      expect(result.seenCount, 1);
      expect(result.mastered, isFalse);
      // `computeReview` 自己按 UTC 算「今天」，与 `logicalDate()`（04:00 切换）
      // 可能差一天，所以这里断言「相对今天正好 +1 天」，而不是绑死日期字符串。
      final diff = DateTime.parse(result.nextReviewDate)
          .difference(DateTime.now());
      expect(diff.inDays, anyOf(0, 1));
      expect(result.nextReviewDate.length, 10);
    });

    test('review 连答 5 次后掌握', () async {
      final repo = WordRepo(db);
      for (var i = 0; i < 5; i++) {
        await repo.review(profileId: 'p1', wordId: 'w_p1', correct: true);
      }
      final item = await repo.get('w_p1', profileId: 'p1');
      expect(item!.extra['reviewStage'], 5);
      expect(item.extra['mastered'], isTrue);
    });

    test('markWrongForReview 把未学过的错词排进待复习（不改掌握度）', () async {
      final repo = WordRepo(db);
      // w_core 在夹具里没有 word_progress 记录（从未学过）。
      await repo.markWrongForReview('p1', ['w_core']);

      final item = await repo.get('w_core', profileId: 'p1');
      expect(item, isNotNull);
      // 只把下次复习日设为今天，其余计数不变。
      expect(item!.extra['nextReviewDate'], logicalDate());
      expect(item.extra['reviewStage'], 0);
      expect(item.extra['correctCount'], 0);
      expect(item.extra['seenCount'], 0);
      expect(item.extra['mastered'], isFalse);

      // 而且现在查到期复习能查到它。
      final due = await repo.list(profileId: 'p1', dueOnly: true);
      expect(due.map((w) => w.id), contains('w_core'));
    });

    test('markWrongForReview 不动已有进度的 stage/correct（只提前到期日）', () async {
      final repo = WordRepo(db);
      // 先答对 2 次，stage=2。
      await repo.review(profileId: 'p1', wordId: 'w_p1', correct: true);
      await repo.review(profileId: 'p1', wordId: 'w_p1', correct: true);
      final before = await repo.get('w_p1', profileId: 'p1');
      expect(before!.extra['reviewStage'], 2);

      await repo.markWrongForReview('p1', ['w_p1']);

      final after = await repo.get('w_p1', profileId: 'p1');
      expect(after!.extra['reviewStage'], 2); // stage 不降
      expect(after.extra['correctCount'], 2); // correct 不减
      expect(after.extra['nextReviewDate'], logicalDate()); // 只是提前到期
    });

    test('markWrongForReview 幂等且空入参安全', () async {
      final repo = WordRepo(db);
      await repo.markWrongForReview('p1', <String>[]);
      await repo.markWrongForReview('p1', ['w_future', 'w_future']);
      await repo.markWrongForReview('p1', ['w_future']);
      final rows = await db.query(
        'word_progress',
        where: 'profile_id = ? AND word_id = ?',
        whereArgs: <Object?>['p1', 'w_future'],
      );
      expect(rows.length, 1); // 只一条记录，不重复插
    });

    test('setFavorite 幂等', () async {
      final repo = WordRepo(db);
      await repo.setFavorite('p1', 'w_p1', true);
      await repo.setFavorite('p1', 'w_p1', true);
      final favs = await repo.list(profileId: 'p1', favoriteOnly: true);
      expect(favs.where((w) => w.id == 'w_p1').length, 1);

      await repo.setFavorite('p1', 'w_p1', false);
      final after = await repo.list(profileId: 'p1', favoriteOnly: true);
      expect(after.map((w) => w.id), isNot(contains('w_p1')));
    });

    test('stats 按级别上限统计', () async {
      final repo = WordRepo(db);
      final s = await repo.stats('p1', 1);
      // P1 只有 w_p1 / w_due / w_future / w_core（w_cross 的 level_id=1）
      expect(s.total, greaterThan(0));
      expect(s.due, greaterThanOrEqualTo(1));
    });

    test('pickForTask 到期待复习优先，其次核心词', () async {
      final repo = WordRepo(db);
      final picked = await repo.pickForTask('p1', 1, 4);
      expect(picked, isNotEmpty);
      // 第一条应该就是到期的 w_due。
      expect(picked.first.id, 'w_due');
    });

    test('categories 去空且按词数倒序', () async {
      final repo = WordRepo(db);
      final cats = await repo.categories();
      expect(cats, isNot(contains('')));
      expect(cats.first, '核心');
    });
  });

  /* ---------------- 内容 ---------------- */

  group('ContentRepo', () {
    test('list join 出 levelCode', () async {
      final repo = ContentRepo(db);
      final items = await repo.list();
      expect(items, isNotEmpty);
      expect(items.first['levelCode'], isNotNull);
      expect(items.first['episodeCount'], greaterThan(0));
    });

    test('list 按 type / category / q 过滤', () async {
      final repo = ContentRepo(db);
      final videos = await repo.list(type: 'video');
      expect(videos.every((c) => c['type'] == 'video'), isTrue);

      final audio = await repo.list(type: 'audio');
      expect(audio.every((c) => c['type'] == 'audio'), isTrue);

      final q = await repo.list(q: '动画');
      expect(q, isNotEmpty);
    });

    test('episode 带出内容的 type', () async {
      final repo = ContentRepo(db);
      final ep = await repo.episode('ep_v1');
      expect(ep, isNotNull);
      expect(ep!['mediaType'], 'video');

      final epAudio = await repo.episode('ep_a1');
      expect(epAudio!['mediaType'], 'audio');
    });

    test('subtitles 空时回退到 episodes.subtitle_url', () async {
      final repo = ContentRepo(db);
      final tracks = await repo.subtitles('ep_v1');
      expect(tracks, isNotEmpty);
      expect(tracks.first['isDefault'], isTrue);
    });

    test('schedule 按 level + day 取官方排课', () async {
      final repo = ContentRepo(db);
      final rows = await repo.schedule(1, 1);
      expect(rows, isNotEmpty);
      expect(rows.first['episodeId'], 'ep_v1');
    });

    test('countByType 统计活跃内容', () async {
      final repo = ContentRepo(db);
      final counts = await repo.countByType();
      expect(counts['video'], 1);
      expect(counts['audio'], 1);
    });
  });

  /* ---------------- 排课一致性（一比一对齐官方） ---------------- */

  group('官方排课一致性', () {
    test('planDayNo 从 1 开始逐天递增', () async {
      final repo = PlanRepo(db);
      expect(await repo.planDayNo('p1', 1, '2026-01-01'), 1);

      // fixture 的排课只到 day_no = 1，所以第 2 天会循环回第 1 天。
      await repo.ensurePlan('p1', '2026-01-01', 1);
      expect(await repo.planDayNo('p1', 1, '2026-01-02'), 1);

      // 换个没排课限制的阶段，验证纯递增。
      expect(await repo.scheduleDayCount(2), 0);
      expect(await repo.planDayNo('p1', 2, '2026-01-01'), 1);
    });

    test('计划任务与该天官方排课逐条对应', () async {
      final repo = PlanRepo(db);
      final plan = await repo.ensurePlan('p1', logicalDate(), 1);
      final tasks = (plan['tasks'] as List<Object?>)
          .cast<Map<String, Object?>>()
          .where((t) => t['taskKind'] == 'watch')
          .toList(growable: false);

      final schedule = await ContentRepo(db).schedule(1, 1);
      final expected = schedule
          .where((s) => s['episodeId'] != null)
          .map((s) => s['episodeId'])
          .toList(growable: false);

      expect(
        tasks.map((t) => t['episodeId']).toList(),
        expected,
        reason: '官方 day 1 排什么，计划就出什么，顺序也一致',
      );
    });

    test('排课缺失时回退到默认模板', () async {
      final repo = PlanRepo(db);
      // P2 没有任何排课 → 应走兼容路径，仍然能出计划
      final plan = await repo.ensurePlan('p1', '2026-03-01', 2);
      final tasks = (plan['tasks'] as List<Object?>).cast<Map<String, Object?>>();
      expect(tasks, isNotEmpty);
      expect(
        tasks.map((t) => t['taskKind']).toSet(),
        contains('watch'),
      );
    });

    test('超出排课总天数会循环回第 1 天', () async {
      final repo = PlanRepo(db);
      // fixture 里只有 day_no = 1，所以任何一天的排课都是 day 1
      expect(await repo.scheduleDayCount(1), 1);
      expect(await repo.planDayNo('p1', 1, '2026-12-31'), 1);
    });
  });

  group('GrowthRepo', () {
    test('house 首次访问自动创建', () async {
      final repo = GrowthRepo(db);
      final house = await repo.house('p1');
      expect(house['treeLevel'], 1);
      expect(house['coins'], 0);
      expect(house['maxLevel'], 20);
    });

    test('addCoins 同日同 refId 只发一次', () async {
      final repo = GrowthRepo(db);
      final first = await repo.addCoins('p1', 3, 'task', 't1');
      final second = await repo.addCoins('p1', 3, 'task', 't1');
      expect(first, 3);
      expect(second, 0);

      final house = await repo.house('p1');
      expect(house['coins'], 3);
    });

    test('addExp 累积到升级', () async {
      final repo = GrowthRepo(db);
      await repo.addExp('p1', 100, 'task', 't1');
      final house = await repo.house('p1');
      expect(house['treeLevel'], 2);
      expect(house['treeExp'], 100);
      expect(house['expInLevel'], 0);
    });

    test('grantGameCoins 按正确率分档', () async {
      final repo = GrowthRepo(db);
      final perfect = await repo.grantGameCoins('p1', correct: 8, total: 8);
      expect(perfect['tier'], 'perfect');
      expect(perfect['coinsGained'], 5);

      // 同日同档去重 → 第二次实际不到账，但 coins 不变。
      await repo.grantGameCoins('p1', correct: 8, total: 8);
      final house = await repo.house('p1');
      expect(house['coins'], 5);
    });

    test('grantGameCoins 70% 以上给 3 币，以下给 0', () async {
      final repo = GrowthRepo(db);
      final pass = await repo.grantGameCoins('p1', correct: 7, total: 10);
      expect(pass['tier'], 'pass');
      expect(pass['coinsGained'], 3);

      final none = await repo.grantGameCoins('p2', correct: 3, total: 10);
      expect(none['tier'], 'none');
      expect(none['coinsGained'], 0);
    });

    test('checkAutoBadges 解锁并奖励 5 币', () async {
      final repo = GrowthRepo(db);
      final earned = await repo.checkAutoBadges('p1', totalTasksDone: 1);
      expect(earned, contains('first_task'));

      final house = await repo.house('p1');
      expect(house['coins'], 5);

      // 再检查一次不应重复解锁。
      final again = await repo.checkAutoBadges('p1', totalTasksDone: 1);
      expect(again, isEmpty);
    });

    test('pullGacha 扣币 + 新装饰入库', () async {
      final repo = GrowthRepo(db);
      // 给足币
      await repo.addCoins('p1', 100, 'test', 'seed');
      final result = await repo.pullGacha('p1');
      expect(result['error'], isNull);
      expect(result['isNew'], isTrue);
      expect(result['cost'], 10);
      expect(result['netCost'], 10);
      expect(result['coinsAfter'], 90);

      final owned = await repo.decorations();
      expect(owned.where((d) => d['owned'] == true).length, 1);
    });

    test('equipDecoration / equippedDecoration', () async {
      final repo = GrowthRepo(db);
      await repo.addCoins('p1', 100, 'test', 'seed');
      final pull = await repo.pullGacha('p1');
      final decoId = (pull['decoration'] as Map<String, Object?>)['id'] as String;

      await repo.equipDecoration('p1', decoId);
      expect(await repo.equippedDecoration('p1'), isNotNull);

      // 没拥有的装饰不能装备
      await repo.equipDecoration('p1', 'dec_rainbow');
      expect(await repo.equippedDecoration('p1'), isNotNull);
    });
  });

  /* ---------------- 计划 ---------------- */

  group('PlanRepo', () {
    test('ensurePlan 按官方排课生成，并带上练/说环节', () async {
      final repo = PlanRepo(db);
      final plan = await repo.ensurePlan('p1', logicalDate(), 1);
      final tasks = plan['tasks'] as List<Object?>;
      final kinds = tasks
          .cast<Map<String, Object?>>()
          .map((t) => t['taskKind'])
          .toSet();
      // 排课里只有 1 条（day 1 / seq 1，指向视频 ep_v1），
      // 所以只有 watch —— 官方一天排几集就几集，不会凭空补 listen。
      expect(kinds, contains('watch'));
      expect(kinds, contains('word'));
      expect(kinds, contains('speak'));
      expect(kinds, isNot(contains('listen')));

      // 看任务必须精准命中官方排课那一条。
      final watch = tasks.cast<Map<String, Object?>>().firstWhere(
            (t) => t['taskKind'] == 'watch',
          );
      expect(watch['episodeId'], 'ep_v1');
      expect(watch['required'], isTrue);
      expect(watch['targetSec'], 120, reason: '目标＝整集时长');
      expect(plan['requiredCount'], greaterThanOrEqualTo(2));
    });

    test('ensurePlan 幂等', () async {
      final repo = PlanRepo(db);
      final a = await repo.ensurePlan('p1', logicalDate(), 1);
      final b = await repo.ensurePlan('p1', logicalDate(), 1);
      expect(a['id'], b['id']);
    });

    test('wordCountForToday 按可用新词数动态决定', () async {
      final repo = PlanRepo(db);
      final n = await repo.wordCountForToday('p1', 1);
      // 夹具里 p1 已有进度的词（w_due / w_future）不算新词；
      // 剩下 w_p1 / w_core 是 P1 新词。可用 ≤3 → 全给。
      expect(n, 2);
    });

    test('completeTask 完成后计划状态推进到 completed', () async {
      final repo = PlanRepo(db);
      final plan = await repo.ensurePlan('p1', logicalDate(), 1);
      final tasks = (plan['tasks'] as List<Object?>).cast<Map<String, Object?>>();
      final requiredTasks =
          tasks.where((t) => t['required'] == true).toList(growable: false);
      // 必做条数由官方排课决定（本 fixture 的 day 1 只有 1 集）+ 词汇练习。
      expect(requiredTasks.length, 2);

      for (final t in requiredTasks) {
        await repo.completeTask(t['id'] as String);
      }

      final after = await repo.todayPlan('p1', logicalDate());
      expect(after!['status'], 'completed');

      final house = await GrowthRepo(db).house('p1');
      // 2 个必做 × 10 exp + 计划完成 20 exp = 40
      final n = requiredTasks.length;
      expect(house['treeExp'], n * 10 + 20);
      // 2 个必做 × 3 币 = 6
      expect(house['coins'], n * 3);
      // 星标：n 个任务 + 计划 2 = n + 2
      final stars = await db.query('profiles', where: 'id = ?', whereArgs: ['p1']);
      expect(stars.first['stars'], n + 2);
    });

    test('checkPlayback 通过并返回配额', () async {
      final repo = PlanRepo(db);
      final r = await repo.checkPlayback('p1', 'ep_v1');
      expect(r['error'], isNull);
      expect(r['ok'], isTrue);
      expect(r['mediaType'], 'video');
      final quota = r['quota'] as Map<String, Object?>;
      expect(quota['dailySec'], kDefaultVideoDailySec);
      expect(quota['unlimited'], isFalse);
    });

    test('checkPlayback 禁播时段拒绝', () async {
      // 把禁播时段设成全天（00:00–23:59），必然命中。
      // 用 replace：夹具已预置了 quiet_start/quiet_end 行（零长度）。
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'quiet_start',
        'value': '00:00',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'quiet_end',
        'value': '23:59',
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      final repo = PlanRepo(db);
      final r = await repo.checkPlayback('p1', 'ep_v1');
      expect(r['error'], 'QUIET_HOURS');
    });

    test('checkPlayback 额度用完后拒绝（hard 模式）', () async {
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'video_daily_sec',
        'value': '60',
      });
      // 把额度用光
      await db.insert('quota_usage', {
        'profile_id': 'p1',
        'usage_date': logicalDate(),
        'media_type': 'video',
        'used_sec': 60,
      });

      final repo = PlanRepo(db);
      final r = await repo.checkPlayback('p1', 'ep_v1');
      expect(r['error'], 'QUOTA_EXHAUSTED');
    });

    test('checkPlayback finish_episode 模式改为软锁', () async {
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'video_daily_sec',
        'value': '60',
      });
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'lock_mode',
        'value': 'finish_episode',
      });
      await db.insert('quota_usage', {
        'profile_id': 'p1',
        'usage_date': logicalDate(),
        'media_type': 'video',
        'used_sec': 60,
      });

      final repo = PlanRepo(db);
      final r = await repo.checkPlayback('p1', 'ep_v1');
      expect(r['error'], isNull);
      expect(r['softLock'], isTrue);
    });

    test('checkPlayback 未完成必做任务时 require_tasks_first 拦截', () async {
      await db.insert('profile_settings', {
        'profile_id': 'p1',
        'key': 'require_tasks_first',
        'value': '1',
      });
      final repo = PlanRepo(db);
      await repo.ensurePlan('p1', logicalDate(), 1);

      final r = await repo.checkPlayback('p1', 'ep_v1');
      expect(r['error'], 'TASKS_REQUIRED');
    });

    test('心跳累计时长并写入 quota_usage / history', () async {
      final repo = PlanRepo(db);
      final session = await repo.createSession('p1', 'ep_v1');
      final sessionId = session['sessionId'] as String;

      await repo.heartbeat(sessionId, positionSec: 10, seq: 1);
      await repo.heartbeat(sessionId, positionSec: 20, seq: 2);

      final usage = await db.query(
        'quota_usage',
        where: 'profile_id = ? AND media_type = ?',
        whereArgs: ['p1', 'video'],
      );
      expect(usage.first['used_sec'], 20);

      final hist = await repo.history('p1');
      expect(hist, isNotEmpty);
      expect(hist.first['positionSec'], 20);
    });

    test('心跳达到 80% 阈值自动完成任务', () async {
      final repo = PlanRepo(db);
      final plan = await repo.ensurePlan('p1', logicalDate(), 1);
      final tasks = (plan['tasks'] as List<Object?>).cast<Map<String, Object?>>();
      final watch = tasks.firstWhere((t) => t['taskKind'] == 'watch');
      final target = watch['targetSec'] as int;

      final session = await repo.createSession(
        'p1',
        watch['episodeId'] as String,
        taskId: watch['id'] as String,
      );
      final sessionId = session['sessionId'] as String;

      // 每次心跳最多计 20 秒，逐段推进到 80%。
      var pos = 0;
      var seq = 0;
      while (pos < target) {
        pos += 20;
        seq++;
        await repo.heartbeat(sessionId, positionSec: pos, seq: seq);
      }

      final rows = await db.query(
        'daily_tasks',
        where: 'id = ?',
        whereArgs: [watch['id']],
      );
      expect(rows.first['status'], 'completed');
    });

    test('swapTask 换一个不同的剧集并计数', () async {
      final repo = PlanRepo(db);
      final plan = await repo.ensurePlan('p1', logicalDate(), 1);
      final tasks = (plan['tasks'] as List<Object?>).cast<Map<String, Object?>>();
      final watch = tasks.firstWhere((t) => t['taskKind'] == 'watch');

      final swapped = await repo.swapTask(watch['id'] as String);
      expect(swapped, isTrue);

      final rows = await db.query(
        'daily_tasks',
        where: 'id = ?',
        whereArgs: [watch['id']],
      );
      // 换集后任务回到 pending、进度归零，且 episodeId 仍是合法剧集。
      expect(rows.first['status'], 'pending');
      expect(rows.first['progress_sec'], 0);
      expect(rows.first['episode_id'], isNotNull);
    });

    test('dailyReport 汇总当日时长', () async {
      final repo = PlanRepo(db);
      await repo.ensurePlan('p1', logicalDate(), 1);
      final session = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(session['sessionId'] as String, positionSec: 60, seq: 1);

      final report = await repo.dailyReport('p1', logicalDate());
      expect(report['videoSec'], 20); // 单次心跳封顶 20 秒
      expect(report['requiredCount'], greaterThan(0));
    });

    test('deleteHistory / clearHistory', () async {
      final repo = PlanRepo(db);
      final s = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(s['sessionId'] as String, positionSec: 30, seq: 1);
      expect(await repo.history('p1'), isNotEmpty);

      await repo.deleteHistory('p1', 'ep_v1');
      expect(await repo.history('p1'), isEmpty);
    });
  });

  /* ---------------- 核心三遍进度 / 晋级（content_progress） ---------------- */

  group('核心三遍进度（content_progress）', () {
    Future<int> viewCount(String profileId, String contentId) async {
      final rows = await db.query(
        'content_progress',
        columns: <String>['view_count'],
        where: 'profile_id = ? AND content_id = ?',
        whereArgs: <Object?>[profileId, contentId],
      );
      return rows.isEmpty ? 0 : (rows.first['view_count'] as int? ?? 0);
    }

    test('看完一集 → 所属内容观看次数 +1', () async {
      final repo = PlanRepo(db);
      final s = await repo.createSession('p1', 'ep_v1');
      // ep_v1 时长 120，≥95% 即 >=114 算看完。
      await repo.heartbeat(s['sessionId'] as String, positionSec: 120, seq: 1);
      expect(await viewCount('p1', 'c_v'), 1);
    });

    test('未看完不计数', () async {
      final repo = PlanRepo(db);
      final s = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(s['sessionId'] as String, positionSec: 30, seq: 1);
      expect(await viewCount('p1', 'c_v'), 0);
    });

    test('同一集反复看不会重复计数（只看首次完成）', () async {
      final repo = PlanRepo(db);
      final s1 = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(s1['sessionId'] as String, positionSec: 120, seq: 1);
      final s2 = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(s2['sessionId'] as String, positionSec: 120, seq: 1);
      expect(await viewCount('p1', 'c_v'), 1);
    });

    test('levelProgressDetail 汇总 coreCount/targetViews/views/percent/items', () async {
      final repo = PlanRepo(db);
      final s = await repo.createSession('p1', 'ep_v1');
      await repo.heartbeat(s['sessionId'] as String, positionSec: 120, seq: 1);

      final challenges = ChallengesRepo(db);
      final detail = await challenges.levelProgressDetail(
        'p1',
        <String, dynamic>{'id': 1},
      );
      expect(detail, isNotNull);
      // P1 有 c_v / c_a 两个核心内容 → 分母 2*3 = 6，看了 c_v 1 遍 → 分子 1。
      expect(detail!['coreCount'], 2);
      expect(detail['targetViews'], 6);
      expect(detail['views'], 1);
      expect(detail['percent'], ((1 / 6) * 100).round().clamp(0, 100));
      final items = (detail['items'] as List).cast<Map<String, dynamic>>();
      final cv = items.firstWhere((e) => e['contentId'] == 'c_v');
      expect(cv['viewCount'], 1);
      expect(cv['done'], isFalse);
    });

    test('看满 3 遍后 done=true，且分子封顶 3', () async {
      // c_v 只有 1 集，反复“完成”同一集不会涨；这里直接手插 3 遍模拟看过 3 遍。
      await db.insert(
        'content_progress',
        <String, Object?>{
          'profile_id': 'p1',
          'content_id': 'c_v',
          'view_count': 3,
          'updated_at': nowIso(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final challenges = ChallengesRepo(db);
      final detail = await challenges.levelProgressDetail(
        'p1',
        <String, dynamic>{'id': 1},
      );
      final items = (detail!['items'] as List).cast<Map<String, dynamic>>();
      final cv = items.firstWhere((e) => e['contentId'] == 'c_v');
      expect(cv['done'], isTrue);
      // views 封顶 3（c_v 3 遍），只有 c_v → 3。
      expect(detail['views'], 3);
    });
  });
}

/// 夹具：一个孩子 + 两个级别 + 内容/剧集/词/进度。
Future<void> _seedFixtures(Database db) async {
  final now = nowIso();
  final today = logicalDate();

  await db.insert('profiles', {
    'id': 'p1',
    'name': '小芽',
    'current_level_id': 1,
    'stars': 0,
    'created_at': now,
    'updated_at': now,
  });
  // 禁播时段设成零长度（开始=结束 = 不限），让 checkPlayback 测试不受
  // 实际运行时刻（夜间会落到默认 21:00–07:00）影响。
  for (final key in ['quiet_start', 'quiet_end']) {
    await db.insert('profile_settings', {
      'profile_id': 'p1',
      'key': key,
      'value': '00:00',
    });
  }
  await db.insert('profiles', {
    'id': 'p2',
    'name': '小苗',
    'current_level_id': 1,
    'stars': 0,
    'created_at': now,
    'updated_at': now,
  });

  // 内容 + 剧集
  await db.insert('contents', {
    'id': 'c_v',
    'type': 'video',
    'title': '核心动画',
    'level_id': 1,
    'content_role': 'core',
    'category': '动画',
    'language': 'en',
    'status': 'active',
    'created_at': now,
    'updated_at': now,
  });
  await db.insert('contents', {
    'id': 'c_a',
    'type': 'audio',
    'title': '核心熏听',
    'level_id': 1,
    'content_role': 'core',
    'category': '儿歌',
    'language': 'en',
    'status': 'active',
    'created_at': now,
    'updated_at': now,
  });

  await db.insert('episodes', {
    'id': 'ep_v1',
    'content_id': 'c_v',
    'title': '第 1 集',
    'episode_no': 1,
    'duration_sec': 120,
    'media_url': 'v/1.mp4',
    'subtitle_url': 's/1.srt',
    'sort': 1,
    'status': 'active',
    'created_at': now,
  });
  await db.insert('episodes', {
    'id': 'ep_v2',
    'content_id': 'c_v',
    'title': '第 2 集',
    'episode_no': 2,
    'duration_sec': 130,
    'media_url': 'v/2.mp4',
    'sort': 2,
    'status': 'active',
    'created_at': now,
  });
  await db.insert('episodes', {
    'id': 'ep_a1',
    'content_id': 'c_a',
    'title': '音频 1',
    'episode_no': 1,
    'duration_sec': 200,
    'media_url': 'a/1.mp3',
    'sort': 1,
    'status': 'active',
    'created_at': now,
  });

  await db.insert('official_schedule', {
    'level_id': 1,
    'day_no': 1,
    'seq': 1,
    'episode_id': 'ep_v1',
    'episode_name': '第 1 集',
    'total_min': 10,
  });

  // 词：4 个 P1 新词（供 wordCountForToday 用），1 个跨阶段词
  Future<void> word(String id, String text, String category, int levelId) async {
    await db.insert('words', {
      'id': id,
      'text': text,
      'meaning': '$text 的意思',
      'level_id': levelId,
      'category': category,
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('word_levels', {'word_id': id, 'level_id': levelId});
  }

  await word('w_p1', 'apple', '核心', 1);
  await word('w_due', 'banana', '核心', 1);
  await word('w_future', 'cat', '生活', 1);
  await word('w_core', 'dog', '核心', 1);

  // 跨阶段词：level_id = 1，但同时挂在 P2 上
  await db.insert('words', {
    'id': 'w_cross',
    'text': 'elephant',
    'meaning': '大象',
    'level_id': 1,
    'category': '核心',
    'status': 'active',
    'created_at': now,
    'updated_at': now,
  });
  await db.insert('word_levels', {'word_id': 'w_cross', 'level_id': 2});

  // 进度：w_due 昨天到期，w_future 明天到期
  await db.insert('word_progress', {
    'profile_id': 'p1',
    'word_id': 'w_due',
    'seen_count': 2,
    'correct_count': 1,
    'review_stage': 1,
    'next_review_date': addDays(today, -1),
    'mastered': 0,
    'last_seen_at': now,
  });
  await db.insert('word_progress', {
    'profile_id': 'p1',
    'word_id': 'w_future',
    'seen_count': 1,
    'correct_count': 1,
    'review_stage': 1,
    'next_review_date': addDays(today, 1),
    'mastered': 0,
    'last_seen_at': now,
  });
}
