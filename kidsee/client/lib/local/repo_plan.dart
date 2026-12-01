/// 每日计划 + 播放配额 + 时长累计（本地实现）。
///
/// 翻译自后端 `server/src/learning.js` 的计划与播放部分：
/// `ensurePlan` / `createPlan` / `markTaskCompleted` / `refreshPlanStatus` /
/// `swapTask` / `checkPlayback` / `createSession` / `heartbeat` /
/// `endSession` / `dailyReport`。
///
/// **刻意简化掉的（单机版不需要）**
///   * 并发播放限制（`activeSessions` / `checkConcurrent`）：一台设备不存在
///     「多端同时刷额度」的问题。
///   * 会话令牌 / 设备校验 / `last_seq` 去重：没有网络重传，不需要防重放。
///   * `plan_templates` 模板表：单机 schema 没有这张表，计划直接用
///     [kDefaultTemplate] 生成（见下方常量，值与后端默认模板等价）。
///   * `quota_rules` / `quota_overrides` / `content_restrictions` /
///     `content_progress` / `play_sessions` / `level_challenges`：
///     单机 schema 里没有这些表。
///
/// **保留的业务规则**
///   * 配额判断（每日额度、单次上限、不限量 = 0）
///   * 禁播时段 `quiet_start` / `quiet_end`（用家长设置里的值）
///   * `require_tasks_first`（先完成今日必做任务才能自由播）
///   * 「播完本集再锁」`lockMode = finish_episode`
///   * 心跳时长累计、90% 完成判定、播放 80% 阈值算任务完成
///   * 换任务上限 [kMaxSwaps] 次
library;

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

// `learning_utils.dart` 也有一个 `isWeekend`；这里只借用它的
// `computeQuota` / `flag`，日期相关的全部走 `local_time.dart`。
import 'learning_utils.dart' hide isWeekend;
import 'local_time.dart';
import 'repo_growth.dart';
import 'repo_words.dart';
// `WordItem` 定义在 word_logic.dart（repo_words.dart 只 re-export 了方法）。
import 'word_logic.dart';

/// 单次换任务的上限（对齐后端 `MAX_SWAPS`）。
const int kMaxSwaps = 3;

/// 视频任务「算完成」的进度阈值（对齐 `VIDEO_THRESHOLD`）。
const double kVideoThreshold = 0.8;

/// 音频任务「算完成」的进度阈值（对齐 `AUDIO_THRESHOLD`）。
const double kAudioThreshold = 0.8;

/// 默认启用的环节（对齐后端 `DEFAULT_STAGES`）。
const List<String> kDefaultStages = <String>['watch', 'listen', 'word', 'speak'];

/// 所有合法环节。
const List<String> kAllStages = kDefaultStages;

/// 单机版的默认计划模板。
///
/// 后端从 `plan_templates` / `plan_template_items` 读，单机没有这两张表，
/// 所以内置一份与后端默认值等价的配置：
///   * 看一集核心动画（必做，目标 10 分钟 / 实际取整集时长）
///   * 听一段核心熏听（必做，目标 10 分钟）
///
/// `(mediaType, role, required, count, targetMin)`
const List<({String mediaType, String role, bool required, int count, int targetMin})>
    kDefaultTemplate = <({String mediaType, String role, bool required, int count, int targetMin})>[
  (mediaType: 'video', role: 'core', required: true, count: 1, targetMin: 10),
  (mediaType: 'audio', role: 'core', required: true, count: 1, targetMin: 10),
];

/// 家长设置里的配额默认值（后端在 `quota_rules` 首次访问时插入同样两份）。
///
/// 读不到设置时用这些值兜底，保证单机「装了就能用」。
const int kDefaultVideoDailySec = 1800; // 30 分钟
const int kDefaultVideoSessionSec = 900; // 15 分钟
const int kDefaultAudioDailySec = 1200; // 20 分钟
const int kDefaultAudioSessionSec = 1200; // 20 分钟
const String kDefaultQuietStart = '21:00';
const String kDefaultQuietEnd = '07:00';

/// 每日计划 / 播放控制的数据访问层。
class PlanRepo {
  PlanRepo(this._db);

  final Database _db;

  /// 词汇仓库：`ensurePlan` 生成「练」环节时要用它挑词。
  late final WordRepo _words = WordRepo(_db);

  /* ================================================================== */
  /* 计划                                                                */
  /* ================================================================== */

  /// 读取某天的计划（含任务），没有就返回 null。
  ///
  /// 与 [ensurePlan] 的区别：这里**不会**生成计划。
  /// 家长看历史某天的计划时应该用这个，否则会凭空给过去生成一份。
  Future<Map<String, Object?>?> todayPlan(String profileId, String date) async {
    final plan = await _planRow(profileId, date);
    if (plan == null) return null;
    return _serializePlan(plan);
  }

  /// 确保某天有计划，没有就生成一份（对齐后端 `ensurePlan()`）。
  ///
  /// **排课真源**：`official_schedule`（由官方《每日播放表》导入）。
  /// 当天的第 N 天取自 [planDayNo]，然后把 day_no = N 的**所有集**按 seq
  /// 顺序全部生成为必做任务 —— 官方一天播几集就几集，不做任何裁剪或重排。
  ///
  /// 当官方排课缺失（未导入资源包 / 该阶段没排课）时，回退到内置模板
  /// [kDefaultTemplate] + 打分选片，保证「装了就能用」。
  ///
  /// 其余环节：
  ///   * **练**（word）：词汇练习，必做。挑词数量按「当前阶段可用的新词数」
  ///     动态决定 —— ≤3 全给、4–6 全给、≥7 给 8（见 [wordCountForToday]）
  ///   * **说**（speak）：开口挑战，选做
  ///
  /// 家长可以关掉某些环节（`profile_settings.daily_stages`），关掉的整段跳过。
  ///
  /// 全程一个事务：计划头 + 任务表要么全成，要么全不成。
  /// 如果计划已存在直接返回（幂等）。
  Future<Map<String, Object?>> ensurePlan(
    String profileId,
    String date,
    int levelId,
  ) async {
    final existing = await _planRow(profileId, date);
    if (existing != null) {
      final existingTasks = await _db.query(
        'daily_tasks',
        columns: const <String>['id'],
        where: 'plan_id = ?',
        whereArgs: <Object?>[existing['id']],
        limit: 1,
      );
      // 已有计划且**有任务** → 直接复用。
      if (existingTasks.isNotEmpty) return _serializePlan(existing);

      // 已有计划但**一条任务都没有** → 丢掉重建。
      //
      // 这会发生于：先导入了内容包但没排课 / 排课导入失败，
      // 生成了一次空计划；之后补导资源也永远读到那个空计划。
      // 不清理的话「今日页永远没有任务」，用户无法自愈。
      await _db.transaction((txn) async {
        await txn.delete('daily_tasks',
            where: 'plan_id = ?', whereArgs: <Object?>[existing['id']]);
        await txn.delete('daily_plans',
            where: 'id = ?', whereArgs: <Object?>[existing['id']]);
      });
    }

    // 选词必须在事务**外**做：`WordRepo.pickForTask` 自己拿 `_db` 查询，
    // sqflite 的同一连接不允许多个事务，嵌套会死锁。
    final wordPicks = await wordCountForToday(profileId, levelId);
    final pickedWords = wordPicks > 0
        ? await _words.pickForTask(profileId, levelId, wordPicks)
        : const <WordItem>[];

    // 第 N 天：官方排课的进度指标。必须在事务外先算好。
    final dayNo = await planDayNo(profileId, levelId, date);

    await _db.transaction((txn) async {
      // 事务里再查一次，防止两次并发调用都判定「不存在」。
      final again = await txn.query(
        'daily_plans',
        where: 'profile_id = ? AND plan_date = ?',
        whereArgs: <Object?>[profileId, date],
        limit: 1,
      );
      if (again.isNotEmpty) return;

      final planId = localUid('plan');
      final stages = await _enabledStagesTxn(txn, profileId);

      await txn.insert('daily_plans', <String, Object?>{
        'id': planId,
        'profile_id': profileId,
        'plan_date': date,
        'level_id': levelId,
        'status': 'pending',
        'enabled_stages': jsonEncode(stages),
        'rewarded': 0,
        'generated_at': nowIso(),
      });

      var sort = 10;

      /// 今天已经排进计划的 content，后面选「拓展」时不再重复。
      final usedContentIds = <String>[];

      // ---- 看 / 听：严格按官方排课（day_no = 今天第几天） ----
      // 官方一天播几集就生成几条任务，顺序就是官方 seq。
      final scheduled = stages.contains('watch') || stages.contains('listen')
          ? await _scheduledTasksTxn(txn, levelId, dayNo)
          : const <Map<String, Object?>>[];

      if (scheduled.isNotEmpty) {
        for (final s in scheduled) {
          final mediaType = (s['contentType'] as String?) == 'audio' ? 'audio' : 'video';
          // 看：目标整集时长；听：目标取整集时长（官方音频集本身就是完整一段）。
          final durationSec = toInt(s['durationSec']);
          final taskTarget = durationSec > 0 ? durationSec : 30;

          await txn.insert('daily_tasks', <String, Object?>{
            'id': localUid('task'),
            'plan_id': planId,
            'media_type': mediaType,
            'task_kind': mediaType == 'video' ? 'watch' : 'listen',
            'role': 'core',
            'content_id': s['contentId'],
            'episode_id': s['episodeId'],
            'title_snapshot': '${s['contentTitle']} · ${s['episodeTitle']}',
            'cover_snapshot': s['coverUrl'],
            'target_sec': taskTarget,
            'required': 1,
            'status': 'pending',
            'sort': sort,
            'reason': '官方排课 · 第$dayNo天第${s['seq']}集',
            'created_at': nowIso(),
          });
          usedContentIds.add('${s['contentId']}');
          sort += 10;
        }
      } else {
        // 官方排课缺席时的兼容路径（旧包 / 未导入资源）。
        for (final item in kDefaultTemplate) {
          final stage = item.mediaType == 'video' ? 'watch' : 'listen';
          if (!stages.contains(stage)) continue;

          // 目标秒数：模板分钟数 × 60，最少 30 秒。
          final targetSec = item.targetMin * 60 < 30 ? 30 : item.targetMin * 60;
          final count = item.count < 1 ? 1 : item.count;

          for (var i = 0; i < count; i++) {
            final chosen = await _chooseEpisodeTxn(
              txn,
              profileId: profileId,
              mediaType: item.mediaType,
              role: item.role,
              levelId: levelId,
              targetSec: targetSec,
              date: date,
              excludeContentIds: usedContentIds,
            );
            if (chosen == null) break;
            usedContentIds.add(chosen.contentId);

            // 视频：目标＝整集时长（要看完）；音频：目标＝模板时长与整集取小。
            final durationSec = chosen.durationSec;
            final taskTarget = item.mediaType == 'video'
                ? durationSec
                : (targetSec < durationSec ? targetSec : durationSec);

            await txn.insert('daily_tasks', <String, Object?>{
              'id': localUid('task'),
              'plan_id': planId,
              'media_type': item.mediaType,
              'task_kind': item.mediaType == 'video' ? 'watch' : 'listen',
              'role': item.role,
              'content_id': chosen.contentId,
              'episode_id': chosen.episodeId,
              'title_snapshot': '${chosen.contentTitle} · ${chosen.episodeTitle}',
              'cover_snapshot': chosen.coverUrl,
              'target_sec': taskTarget,
              'required': item.required ? 1 : 0,
              'status': 'pending',
              'sort': sort,
              'reason': chosen.reason,
              'created_at': nowIso(),
            });
            sort += 10;
          }
        }
      }

      // ---- 拓展动画（选做）----
      // 原版 Today 的「拓展动画」卡：官方排课之外再推一集同级别视频。
      // 不是必做，也不参与今天的完成度判定，纯粹是"还想再看一集"的补充。
      // 以前完全不生成这类任务，所以 Today 上永远看不到这张卡。
      if (stages.contains('watch')) {
        final extra = await _chooseEpisodeTxn(
          txn,
          profileId: profileId,
          mediaType: 'video',
          role: 'expand',
          levelId: levelId,
          targetSec: 300,
          date: date,
          excludeContentIds: usedContentIds,
        );
        if (extra != null) {
          usedContentIds.add(extra.contentId);
          await txn.insert('daily_tasks', <String, Object?>{
            'id': localUid('task'),
            'plan_id': planId,
            'media_type': 'video',
            'task_kind': 'watch',
            'role': 'expand',
            'content_id': extra.contentId,
            'episode_id': extra.episodeId,
            'title_snapshot': '${extra.contentTitle} · ${extra.episodeTitle}',
            'cover_snapshot': extra.coverUrl,
            'target_sec': extra.durationSec > 0 ? extra.durationSec : 300,
            'required': 0,
            'status': 'pending',
            'sort': sort,
            'reason': '同级别的拓展动画，想看再看',
            'created_at': nowIso(),
          });
          sort += 10;
        }
      }

      // ---- 练：词汇练习（必做） ----
      // 挑词已经在事务外完成（见上面的 pickedWords）。
      if (stages.contains('word') && pickedWords.isNotEmpty) {
        final hasReview = pickedWords.any(
          (w) => toInt(w.extra['reviewStage']) > 0,
        );
        await txn.insert('daily_tasks', <String, Object?>{
          'id': localUid('task'),
          'plan_id': planId,
          'media_type': 'video',
          'task_kind': 'word',
          'role': 'core',
          'title_snapshot': '词汇练习 · ${pickedWords.length} 个词',
          'cover_snapshot': '',
          'target_sec': 0,
          'required': 1,
          'status': 'pending',
          'word_count': pickedWords.length,
          'sort': sort,
          'reason': hasReview ? '包含今天需要复习的单词' : '当前级别的新单词',
          'created_at': nowIso(),
        });
        sort += 10;
      }

      // ---- 说：开口挑战（选做） ----
      if (stages.contains('speak')) {
        final target = await _pickSpeakTargetTxn(txn, profileId, levelId);
        if (target != null) {
          await txn.insert('daily_tasks', <String, Object?>{
            'id': localUid('task'),
            'plan_id': planId,
            'media_type': 'audio',
            'task_kind': 'speak',
            'role': 'expand',
            'content_id': null,
            'episode_id': null,
            'title_snapshot': '开口挑战 · ${target.text}',
            'cover_snapshot': target.cover,
            'target_sec': 0,
            'required': 0,
            'status': 'pending',
            'pass_score': 60,
            'target_text': target.text,
            'sort': sort,
            'reason': '跟着读一遍，录音会自动打分',
            'created_at': nowIso(),
          });
          sort += 10;
        }
      }
    });

    final plan = await _planRow(profileId, date);
    // 极端情况下（并发写入失败）返回一个空计划壳，避免向 UI 抛 null。
    return plan == null
        ? <String, Object?>{'date': date, 'profileId': profileId, 'tasks': const <Object?>[]}
        : _serializePlan(plan);
  }

  /// 今天是这个阶段的第几个学习日（1-based）。
  ///
  /// 官方语义：每个阶段从第 1 天开始逐天解锁；**没学的那天不占序号**。
  /// 所以这里数的是「这个阶段里已经存在计划的天数」，而不是日历差。
  ///
  /// * 这个阶段第一次用 → 1
  /// * 已有 N 天计划 → N + 1
  /// * 排课表里没有的天（超出总数）回卷到第 1 天 —— 官方数据本身就是循环。
  Future<int> planDayNo(String profileId, int levelId, String date) async {
    final rows = await _db.query(
      'daily_plans',
      columns: <String>['plan_date'],
      where: 'profile_id = ? AND level_id = ?',
      whereArgs: <Object?>[profileId, levelId],
      orderBy: 'plan_date',
    );
    final dates = rows
        .map((r) => (r['plan_date'] as String?) ?? '')
        .where((d) => d.isNotEmpty && d.compareTo(date) <= 0)
        .toList(growable: false);

    // 当前日期已经在里面 → 它就是第 len 天（防止重复计算）。
    final dayNo = dates.isEmpty ? 1 : dates.length + (dates.last == date ? 0 : 1);

    // 超出阶段总天数就循环回第 1 天（官方数据本身就是循环播放的）。
    final total = await scheduleDayCount(levelId);
    if (total > 0 && dayNo > total) {
      return ((dayNo - 1) % total) + 1;
    }
    return dayNo < 1 ? 1 : dayNo;
  }

  /// 某阶段官方排课一共有多少天；没导入排课返回 0。
  Future<int> scheduleDayCount(int levelId) async {
    final rows = await _db.rawQuery(
      'SELECT MAX(day_no) AS d FROM official_schedule WHERE level_id = ?',
      <Object?>[levelId],
    );
    return toInt(rows.first['d']);
  }

  /// 取某阶段第 [dayNo] 天的官方排课（seq 升序），并 join 出可播放的剧集信息。
  ///
  /// 返回空列表 = 该阶段没有导入排课 → 调用方走兼容路径。
  Future<List<Map<String, Object?>>> _scheduledTasksTxn(
    Transaction txn,
    int levelId,
    int dayNo,
  ) async {
    final rows = await txn.rawQuery(
      '''
      SELECT s.seq, s.episode_name, s.total_min,
             e.id AS episode_id, e.title AS ep_title,
             e.duration_sec, e.cover_url AS ep_cover,
             c.id AS content_id, c.title AS content_title,
             c.type AS content_type, c.cover_url AS content_cover
      FROM official_schedule s
      LEFT JOIN episodes e ON e.id = s.episode_id
      LEFT JOIN contents c ON c.id = e.content_id
      WHERE s.level_id = ? AND s.day_no = ?
      ORDER BY s.seq
      ''',
      <Object?>[levelId, dayNo],
    );

    final out = <Map<String, Object?>>[];
    for (final r in rows) {
      // 排课行没匹配到剧集（导入时 episode_id 为 NULL）→ 跳过，不能凭空造任务。
      final episodeId = r['episode_id'] as String?;
      if (episodeId == null) continue;
      out.add(<String, Object?>{
        'seq': toInt(r['seq']),
        'episodeId': episodeId,
        'episodeTitle': (r['ep_title'] as String?) ?? (r['episode_name'] as String?) ?? '',
        'contentId': r['content_id'],
        'contentTitle': (r['content_title'] as String?) ?? '',
        'contentType': (r['content_type'] as String?) ?? 'video',
        'durationSec': toInt(r['duration_sec']),
        'coverUrl': _emptyTo(
          (r['ep_cover'] as String?) ?? '',
          (r['content_cover'] as String?) ?? '',
        ),
      });
    }
    return out;
  }

  /// 当天该学多少个词（对齐后端 `wordCountForToday()`）。
  ///
  /// 依据「当前阶段可用的**新**词数」（没有任何进度记录的词）：
  ///   * `<= 3` → 全给（至少 1）
  ///   * `<= 6` → 全给
  ///   * 其余   → 8
  ///
  /// 阶段归属用 `word_levels` 多对多判断，没有多对多记录的词回退到
  /// `level_id <= levelId`（与 [WordRepo.list] 同口径）。
  Future<int> wordCountForToday(String profileId, int levelId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT COUNT(1) AS n FROM words w
      LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
      WHERE w.status = 'active' AND p.word_id IS NULL
        AND (
          EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)
          OR (w.level_id <= ? AND NOT EXISTS
              (SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id))
        )
      ''',
      <Object?>[profileId, levelId, levelId],
    );
    final available = toInt(rows.first['n']);
    if (available <= 3) return available < 1 ? 1 : available;
    if (available <= 6) return available;
    return 8;
  }

  /// 标记任务完成（对齐后端 `markTaskCompleted()`）。
  ///
  /// 副作用链（全部在同一个事务里）：
  ///   1. 任务置 completed，`progress_sec` 拉满到 `target_sec`
  ///   2. 星标账本 +1（`star_ledger` 唯一约束做去重），`profiles.stars` +1
  ///   3. 重新计算计划状态（[refreshPlanStatus]）；计划因此达标时
  ///      +2 星 +20 经验，并标记 `rewarded = 1`（只发一次）
  ///   4. +10 经验（`task`）、+3 币（`task`），都走 `coin_ledger` 的去重
  ///
  /// [by] 是完成来源（`system` / `playback` / 家长），写进 `completed_by`
  /// 便于排查。注意单机 schema 的 `daily_tasks` 没有 `completed_by` 列，
  /// 所以这里只用作参数留档，不落库。
  Future<void> completeTask(String taskId, {String by = 'system'}) async {
    await _db.transaction((txn) async {
      final taskRows = await txn.query(
        'daily_tasks',
        where: 'id = ?',
        whereArgs: <Object?>[taskId],
        limit: 1,
      );
      if (taskRows.isEmpty) return;
      final task = taskRows.first;
      if ((task['status'] as String?) == 'completed') return;

      final planId = task['plan_id'] as String;

      await txn.update(
        'daily_tasks',
        <String, Object?>{
          'status': 'completed',
          'completed_at': nowIso(),
          'progress_sec': toInt(task['target_sec']),
        },
        where: 'id = ?',
        whereArgs: <Object?>[taskId],
      );

      // 谁的任务？计划头上有 profile_id。
      final planRows = await txn.query(
        'daily_plans',
        columns: <String>['id', 'profile_id', 'plan_date'],
        where: 'id = ?',
        whereArgs: <Object?>[planId],
        limit: 1,
      );
      if (planRows.isEmpty) return;
      final profileId = planRows.first['profile_id'] as String;

      // 任务完成 +1 星（id 用 taskId，天然一任务一星）。
      await _awardStarTxn(txn, profileId, 'task', taskId, 1);

      final planStatus = await _refreshPlanStatusTxn(txn, planId);

      // 计划整体完成：+2 星 +20 经验（币不发，对齐官方「每条内容 3 币」）。
      if (planStatus['justCompleted'] == true) {
        await _awardStarTxn(txn, profileId, 'daily_plan', planId, 2);
        await _addExpTxn(txn, profileId, 20, 'daily_plan', planId);
      }

      // 完成任务本身的成长奖励。
      await _addExpTxn(txn, profileId, 10, 'task', taskId);
      await _addCoinsTxn(txn, profileId, 3, 'task', taskId);
    });
  }

  /// 换一个任务的内容（对齐后端 `swapTask()`）。
  ///
  /// 限制：
  ///   * 只能换**今天**的计划
  ///   * 已完成的任务不能换
  ///   * 每个任务最多换 [kMaxSwaps] 次
  ///   * 换不到替代内容（内容库空）时返回 false
  ///
  /// 返回是否真的换了。
  Future<bool> swapTask(String taskId) async {
    final today = logicalDate();

    return _db.transaction((txn) async {
      final rows = await txn.rawQuery(
        '''
        SELECT t.*, p.plan_date AS plan_date, p.level_id AS plan_level_id,
               p.profile_id AS plan_profile_id
        FROM daily_tasks t
        JOIN daily_plans p ON p.id = t.plan_id
        WHERE t.id = ?
        LIMIT 1
        ''',
        <Object?>[taskId],
      );
      if (rows.isEmpty) return false;

      final task = rows.first;
      if ((task['plan_date'] as String?) != today) return false;
      if ((task['status'] as String?) == 'completed') return false;
      // 单机 schema 的 `daily_tasks` 没有 swap_count 列，换次数不进库；
      // 上限由 UI 自己统计（一次会话内最多换 kMaxSwaps 次）。
      if (toInt(task['swap_count']) >= kMaxSwaps) return false;
      // 「练」「说」这两类任务没有可替换的剧集。
      final mediaType = (task['media_type'] as String?) ?? 'video';
      if (mediaType != 'video' && mediaType != 'audio') return false;

      final planId = task['plan_id'] as String;
      final profileId = task['plan_profile_id'] as String;
      final levelId = toInt(task['plan_level_id']);

      // 本计划里已用到的内容，换的时候不能重复。
      final used = await txn.query(
        'daily_tasks',
        columns: <String>['content_id'],
        where: 'plan_id = ? AND content_id IS NOT NULL',
        whereArgs: <Object?>[planId],
      );
      final usedIds = used
          .map((r) => r['content_id'] as String?)
          .whereType<String>()
          .toList(growable: false);

      final chosen = await _chooseEpisodeTxn(
        txn,
        profileId: profileId,
        mediaType: mediaType,
        role: (task['role'] as String?) ?? 'core',
        levelId: levelId,
        targetSec: toInt(task['target_sec']),
        date: today,
        excludeContentIds: usedIds,
      );
      if (chosen == null) return false;

      final durationSec = chosen.durationSec;
      final oldTarget = toInt(task['target_sec']);
      final taskTarget = mediaType == 'video'
          ? durationSec
          : (oldTarget < durationSec ? oldTarget : durationSec);

      await txn.update(
        'daily_tasks',
        <String, Object?>{
          'content_id': chosen.contentId,
          'episode_id': chosen.episodeId,
          'title_snapshot': '${chosen.contentTitle} · ${chosen.episodeTitle}',
          'cover_snapshot': chosen.coverUrl,
          'target_sec': taskTarget,
          'progress_sec': 0,
          'status': 'pending',
          'completed_at': null,
          'reason': chosen.reason,
        },
        where: 'id = ?',
        whereArgs: <Object?>[taskId],
      );

      await _refreshPlanStatusTxn(txn, planId);
      return true;
    });
  }

  /* ================================================================== */
  /* 播放前检查                                                          */
  /* ================================================================== */

  /// 播放前检查（对齐后端 `checkPlayback()`）。
  ///
  /// 按顺序判断，**命中即返回**（返回值里的 `error` 非空就算拒绝）：
  ///   1. `CONTENT_UNAVAILABLE` —— 剧集/内容已下架
  ///   2. `QUIET_HOURS`        —— 现在是禁播时段（返回 `quietEnd` 供 UI 提示）
  ///   3. `QUOTA_EXHAUSTED`    —— 今日额度用完；但 `lockMode == finish_episode` 时
  ///      改为**软锁**（`softLock: true`），允许看完这一集
  ///   4. `TASKS_REQUIRED`     —— 家长要求「先完成任务」，而今天还有必做没做完，
  ///      且这次播放不是从某个任务进来的
  ///   5. `FREE_PLAY_DISABLED` —— 自由播放被关掉，且没有带 taskId
  ///
  /// 通过时返回 `{ok: true, episode, mediaType, quota, task, softLock}`。
  ///
  /// 单机版简化：不再做并发会话数量检查。
  Future<Map<String, Object?>> checkPlayback(
    String profileId,
    String episodeId, {
    String? taskId,
  }) async {
    final ep = await _episodeWithContent(episodeId);
    if (ep == null) {
      return <String, Object?>{
        'error': 'CONTENT_UNAVAILABLE',
        'message': '内容已下架或不可播放',
      };
    }

    final mediaType = (ep['media_type'] as String?) ?? 'video';
    final quota = await _quota(profileId, mediaType);

    // 2) 禁播时段：晚 21:00 – 早 07:00（可被家长设置覆盖）。
    if (quota['quietNow'] == true) {
      return <String, Object?>{
        'error': 'QUIET_HOURS',
        'message': '现在是休息时段，${quota['quietEnd']} 之后再来吧',
        'quota': quota,
      };
    }

    // 3) 额度：不限量时 `remainingSec == -1`，直接跳过。
    final unlimited = quota['unlimited'] == true;
    final remaining = toInt(quota['remainingSec']);
    var softLock = false;
    if (!unlimited && remaining <= 0) {
      if ((quota['lockMode'] as String?) == 'finish_episode') {
        // 「播完本集再锁」：不拦，只提示这是最后一集。
        softLock = true;
      } else {
        return <String, Object?>{
          'error': 'QUOTA_EXHAUSTED',
          'message': mediaType == 'video' ? '今天的视频时间用完了' : '今天的音频时间用完了',
          'quota': quota,
        };
      }
    }

    // 4) 先完成任务：今天还有必做未完成，且不是从任务进来的。
    if (quota['requireTasksFirst'] == true) {
      final open = await _openRequiredTasks(profileId);
      final fromOpenTask = taskId != null && open.any((t) => t['id'] == taskId);
      if (open.isNotEmpty && !fromOpenTask) {
        return <String, Object?>{
          'error': 'TASKS_REQUIRED',
          'message': '先完成今天的计划，再自由观看',
          'openTasks': open,
        };
      }
    }

    // 5) 自由播放开关。
    if (quota['freePlayEnabled'] == false && taskId == null) {
      return <String, Object?>{
        'error': 'FREE_PLAY_DISABLED',
        'message': '自由播放已关闭，请从今日计划进入',
      };
    }

    return <String, Object?>{
      'ok': true,
      'episode': ep,
      'mediaType': mediaType,
      'quota': quota,
      'task': taskId == null ? null : await _taskRow(taskId),
      'softLock': softLock,
      'lockAfterEpisode': softLock,
      'message': softLock ? '额度已用完，这一集可以看完，之后就要休息了' : null,
    };
  }

  /* ================================================================== */
  /* 播放会话 / 时长累计                                                  */
  /* ================================================================== */

  /// 首页要的 `quota`：`{video, audio, date}`，与后端 `/home` 里同构。
  ///
  /// 后端首页是把两份 `computeQuota()` 拼成一个 `QuotaPair`，这里直接
  /// 复用内部 [_quota]，保证「首页进度条」与「播放前检查」用的是同一套口径
  /// （否则会出现首页显示还有 5 分钟、点进去却被拦的诡异情况）。
  Future<Map<String, Object?>> homeQuota(String profileId) async {
    final video = await _quota(profileId, 'video');
    final audio = await _quota(profileId, 'audio');
    return <String, Object?>{
      'video': video,
      'audio': audio,
      'date': logicalDate(),
    };
  }

  /// 开始一次播放会话。
  ///
  /// 单机 schema 没有 `play_sessions` 表，会话状态改成由 UI 持有
  /// （`sessionId` 只是个标识），**时长累计直接落 `quota_usage`**，
  /// 由 [heartbeat] 与 [endSession] 推进。
  ///
  /// 返回：
  ///   * `sessionId` / `episodeId` / `taskId` / `mediaType`
  ///   * `startedAt` / `effectiveSec` / `positionSec` / `usageDate`
  Future<Map<String, Object?>> createSession(
    String profileId,
    String episodeId, {
    String? taskId,
    String? deviceId,
  }) async {
    final ep = await _episodeWithContent(episodeId);
    final mediaType = (ep?['media_type'] as String?) ?? 'video';
    final sessionId = localUid('sess');
    final now = nowIso();

    // 会话本身不落库；只把「今天这一集开场了」记进历史，方便「继续观看」。
    await _db.transaction((txn) async {
      await txn.insert(
        'history',
        <String, Object?>{
          'profile_id': profileId,
          'episode_id': episodeId,
          'position_sec': 0,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    });

    // 登记会话，让后续 [heartbeat] / [endSession] 能找回剧集与任务。
    PlanRepo.sessionStore[sessionId] = _Session(
      profileId: profileId,
      episodeId: episodeId,
      taskId: taskId,
      mediaType: mediaType,
    );

    return <String, Object?>{
      'sessionId': sessionId,
      'profileId': profileId,
      'episodeId': episodeId,
      'taskId': taskId,
      'mediaType': mediaType,
      'deviceId': deviceId,
      'startedAt': now,
      'effectiveSec': 0,
      'positionSec': 0,
      'status': 'active',
      'usageDate': logicalDate(),
    };
  }

  /// `sessionId` → 会话信息（内存表，进程内有效）。
  ///
  /// 单机 schema 没有 `play_sessions`，会话元数据（哪一集、哪个任务）
  /// 只需要活到播放器关闭为止，所以放在内存里就够。
  ///
  /// **注意：这是 `static` 的。** 播放页每次都是 `LocalApp.instance()`
  /// 拿到同一个 [PlanRepo] 实例，但页面上任何一次 `LocalApp.instance()`
  /// 的 await 期间都可能有新的仓库实例（测试里尤其常见），会话如果存在
  /// 实例字段上会丢。放成 static 后，`sessionId` 在整个进程里都能找回。
  ///
  /// 类型是 `Map<String, Object?>` 而不是 `Map<String, _Session>`：
  /// `_Session` 是私有类，暴露成 public 静态字段会触发 lint
  /// （library_private_types_in_public_api）。内部只用到 `_Session`
  /// 的几个字段，外面也从不解包，所以用一个更宽的类型更干净。
  static final Map<String, Object?> sessionStore = <String, Object?>{};

  /// 从 [sessionStore] 取出来的值还原成 [_Session]。
  ///
  /// 类型对不上（被外部写脏）时返回 null，心跳与结束时直接跳过，
  /// 不会把播放器的定时器带崩。
  _Session? _sessionOf(Object? value) => value is _Session ? value : null;

  /// 心跳：累计播放时长，并推进任务进度。
  ///
  /// [positionSec] 是播放器当前进度，[seq] 是客户端自增的心跳序号
  /// （单机版不做重放去重，保留只为调用方签名不变）。
  ///
  /// 业务规则（对齐后端 `heartbeat()`，去掉并发/令牌部分）：
  ///   * **计入秒数取位置增量**（`positionSec - 上次位置`，封顶 20 秒/次），
  ///     与后端「客户端上报 `playedSec`」等价但不需要信任客户端
  ///   * 额度用尽 → 不再累计（`finish_episode` 模式下允许播完这一集）
  ///   * 单次会话上限 `session_sec` 到了 → 停止累计
  ///   * 进度 ≥ 95% 视为看完（`watch_progress.completed = 1`）
  ///   * 任务进度按**实际计入的秒数**累加；达到 `target_sec × 阈值` 自动完成任务
  Future<void> heartbeat(
    String sessionId, {
    required int positionSec,
    required int seq,
  }) async {
    final session = _sessionOf(sessionStore[sessionId]);
    if (session == null) return;

    // 位置增量：向后拖动进度条不算学习时长。
    final delta = positionSec - session.lastPositionSec;
    final requested = delta > 0 ? (delta > 20 ? 20 : delta) : 0;
    session.lastPositionSec = positionSec > 0 ? positionSec : session.lastPositionSec;

    final applied = await _applyPlayback(
      profileId: session.profileId,
      episodeId: session.episodeId,
      mediaType: session.mediaType,
      taskId: session.taskId,
      positionSec: positionSec,
      requestedSec: requested,
      sessionSec: session.effectiveSec,
    );
    session.effectiveSec += applied;
  }

  /// 结束会话：把最后一段时长结掉，并把会话从内存表移除。
  Future<void> endSession(String sessionId, {int positionSec = 0}) async {
    final session = _sessionOf(sessionStore.remove(sessionId));
    if (session == null) return;

    final delta = positionSec - session.lastPositionSec;
    final requested = delta > 0 ? (delta > 20 ? 20 : delta) : 0;
    await _applyPlayback(
      profileId: session.profileId,
      episodeId: session.episodeId,
      mediaType: session.mediaType,
      taskId: session.taskId,
      positionSec: positionSec > 0 ? positionSec : session.lastPositionSec,
      requestedSec: requested,
      sessionSec: session.effectiveSec,
    );
  }

  /* ================================================================== */
  /* 历史                                                                */
  /* ================================================================== */

  /// 最近播放（按时间倒序）。
  ///
  /// 字段对齐后端 `/profiles/:id/history`：剧集 + 内容 + 级别 code，
  /// 方便首页直接渲染「继续观看」卡片。
  Future<List<Map<String, Object?>>> history(
    String profileId, {
    int limit = 40,
  }) async {
    final safeLimit = limit <= 0 ? 40 : (limit > 100 ? 100 : limit);
    final rows = await _db.rawQuery(
      '''
      SELECT h.position_sec, h.updated_at,
        e.id AS episode_id, e.title AS episode_title,
        e.duration_sec, e.cover_url,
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

  /// 删除某个孩子的某集历史（家长清理用）。
  Future<void> deleteHistory(String profileId, String episodeId) async {
    await _db.transaction((txn) async {
      await txn.delete(
        'history',
        where: 'profile_id = ? AND episode_id = ?',
        whereArgs: <Object?>[profileId, episodeId],
      );
      // 续播位置属于「历史」的一部分，一并清掉。
      await txn.delete(
        'watch_progress',
        where: 'profile_id = ? AND episode_id = ?',
        whereArgs: <Object?>[profileId, episodeId],
      );
    });
  }

  /// 清空某个孩子的全部历史与续播位置。
  Future<void> clearHistory(String profileId) async {
    await _db.transaction((txn) async {
      await txn.delete('history', where: 'profile_id = ?', whereArgs: <Object?>[profileId]);
      await txn.delete(
        'watch_progress',
        where: 'profile_id = ?',
        whereArgs: <Object?>[profileId],
      );
    });
  }

  /* ================================================================== */
  /* 每日报告                                                            */
  /* ================================================================== */

  /// 某天的学习报告（对齐后端 `dailyReport()`）。
  ///
  /// 包含：计划快照、视频/音频时长、按分类的时长分布、必做完成数。
  Future<Map<String, Object?>> dailyReport(String profileId, String date) async {
    final plan = await _planRow(profileId, date);
    final serialized = plan == null ? null : await _serializePlan(plan);

    // 当日用量（`quota_usage` 按 media_type 分行）。
    final usageRows = await _db.query(
      'quota_usage',
      where: 'profile_id = ? AND usage_date = ?',
      whereArgs: <Object?>[profileId, date],
    );
    final usage = <String, int>{for (final r in usageRows) r['media_type'] as String: toInt(r['used_sec'])};
    final videoSec = usage['video'] ?? 0;
    final audioSec = usage['audio'] ?? 0;

    // 分类分布：从历史里拿不到足够信息，用当天的任务快照统计
    // （单机版没有 play_sessions，这是可接受的近似）。
    final categories = <Map<String, Object?>>[];
    if (serialized != null) {
      final tasks = (serialized['tasks'] as List<Object?>?) ?? const <Object?>[];
      final byCategory = <String, int>{};
      for (final t in tasks) {
        final m = t as Map<String, Object?>;
        final mediaType = (m['mediaType'] as String?) ?? 'video';
        final key = mediaType;
        byCategory[key] = (byCategory[key] ?? 0) + toInt(m['progressSec']);
      }
      for (final e in byCategory.entries) {
        categories.add(<String, Object?>{
          'category': '',
          'mediaType': e.key,
          'sec': e.value,
        });
      }
    }

    final requiredDone = toInt(serialized?['requiredDone']);
    final requiredCount = toInt(serialized?['requiredCount']);

    return <String, Object?>{
      'date': date,
      'plan': serialized,
      'videoSec': videoSec,
      'audioSec': audioSec,
      'videoMin': _round1(videoSec / 60),
      'audioMin': _round1(audioSec / 60),
      'totalSec': videoSec + audioSec,
      'sessions': <Map<String, Object?>>[
        <String, Object?>{'mediaType': 'video', 'sec': videoSec},
        <String, Object?>{'mediaType': 'audio', 'sec': audioSec},
      ],
      'categories': categories,
      'requiredDone': requiredDone,
      'requiredCount': requiredCount,
      'completionPct': toInt(serialized?['progressPct']),
    };
  }

  /* ================================================================== */
  /* 内部：计划                                                          */
  /* ================================================================== */

  /// 取计划头（不含任务）。
  Future<Map<String, Object?>?> _planRow(String profileId, String date) async {
    final rows = await _db.query(
      'daily_plans',
      where: 'profile_id = ? AND plan_date = ?',
      whereArgs: <Object?>[profileId, date],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  /// 计划 → 对外结构（对齐后端 `serializePlan()`）。
  Future<Map<String, Object?>> _serializePlan(Map<String, Object?> plan) async {
    final planId = plan['id'] as String;
    final rows = await _db.query(
      'daily_tasks',
      where: 'plan_id = ?',
      whereArgs: <Object?>[planId],
      orderBy: 'sort, id',
    );

    final tasks = rows.map(_serializeTask).toList(growable: false);
    final required = tasks.where((t) => t['required'] == true).toList(growable: false);
    final requiredDone = required.where((t) => t['status'] == 'completed').length;
    final completedCount = tasks.where((t) => t['status'] == 'completed').length;

    final levelRows = await _db.query(
      'levels',
      where: 'id = ?',
      whereArgs: <Object?>[plan['level_id']],
      limit: 1,
    );

    return <String, Object?>{
      'id': planId,
      'profileId': plan['profile_id'],
      'date': plan['plan_date'],
      'levelId': toInt(plan['level_id']),
      'level': levelRows.isEmpty ? null : levelRows.first,
      'status': plan['status'],
      'tasks': tasks,
      'requiredCount': required.length,
      'requiredDone': requiredDone,
      'totalCount': tasks.length,
      'completedCount': completedCount,
      'progressPct': required.isEmpty
          ? 0
          : (requiredDone / required.length * 100).round(),
      'generatedAt': plan['generated_at'],
      'completedAt': plan['completed_at'],
      'enabledStages': _safeJsonArray((plan['enabled_stages'] as String?) ?? ''),
    };
  }

  /// 任务 row → 对外结构（对齐后端 `serializeTask()`）。
  Map<String, Object?> _serializeTask(Map<String, Object?> row) {
    final targetSec = toInt(row['target_sec']);
    final progressSec = toInt(row['progress_sec']);
    final percent = targetSec > 0
        ? ((progressSec / targetSec) * 100).round().clamp(0, 100)
        : 0;

    return <String, Object?>{
      'id': row['id'],
      'mediaType': row['media_type'],
      'taskKind': toInt(0) == 0 && (row['task_kind'] as String?) != null
          ? row['task_kind']
          : row['media_type'],
      'role': row['role'],
      'contentId': row['content_id'],
      'episodeId': row['episode_id'],
      'title': row['title_snapshot'],
      'coverUrl': row['cover_snapshot'],
      'targetSec': targetSec,
      'wordCount': toInt(row['word_count']),
      'passScore': toInt(row['pass_score']) == 0 ? 60 : toInt(row['pass_score']),
      'targetWord': row['target_text'],
      'required': toBool(row['required']),
      'status': row['status'],
      'completedAt': row['completed_at'],
      'progressSec': progressSec,
      'progressPct': percent,
      'sort': toInt(row['sort']),
      'reason': row['reason'],
      'canSwap': (row['status'] as String?) != 'completed',
    };
  }

  /// 解析 `enabled_stages` 的 JSON；坏了就用默认值。
  List<String> _safeJsonArray(String text) {
    if (text.isEmpty) return List<String>.of(kDefaultStages);
    try {
      final parsed = jsonDecode(text);
      if (parsed is! List) return List<String>.of(kDefaultStages);
      return parsed.whereType<String>().toList(growable: false);
    } catch (_) {
      return List<String>.of(kDefaultStages);
    }
  }

  /// 今天的启用环节：`profile_settings.daily_stages` → 默认全开。
  Future<List<String>> _enabledStagesTxn(Transaction txn, String profileId) async {
    final rows = await txn.query(
      'profile_settings',
      where: 'profile_id = ? AND key = ?',
      whereArgs: <Object?>[profileId, 'daily_stages'],
      limit: 1,
    );
    if (rows.isEmpty) return List<String>.of(kDefaultStages);
    final raw = (rows.first['value'] as String?) ?? '';
    if (raw.isEmpty) return List<String>.of(kDefaultStages);
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! List) return List<String>.of(kDefaultStages);
      // 只保留白名单里的环节
      final list = parsed.whereType<String>().where(kAllStages.contains).toList();
      return list.isEmpty ? List<String>.of(kDefaultStages) : list;
    } catch (_) {
      return List<String>.of(kDefaultStages);
    }
  }

  /// 重算计划状态（对齐后端 `refreshPlanStatus()`）。
  Future<Map<String, Object?>> _refreshPlanStatusTxn(
    Transaction txn,
    String planId,
  ) async {
    final planRows = await txn.query(
      'daily_plans',
      where: 'id = ?',
      whereArgs: <Object?>[planId],
      limit: 1,
    );
    if (planRows.isEmpty) {
      return <String, Object?>{'status': 'pending', 'justCompleted': false};
    }
    final plan = planRows.first;

    final tasks = await txn.query(
      'daily_tasks',
      where: 'plan_id = ?',
      whereArgs: <Object?>[planId],
    );

    var requiredCount = 0;
    var requiredDone = 0;
    var skipped = 0;
    for (final t in tasks) {
      final isRequired = toBool(t['required']);
      final status = (t['status'] as String?) ?? 'pending';
      if (isRequired) {
        requiredCount++;
        if (status == 'completed') requiredDone++;
      }
      if (status == 'skipped') skipped++;
    }

    var status = 'pending';
    if (requiredDone > 0) status = 'in_progress';
    if (requiredCount > 0 && requiredDone == requiredCount) status = 'completed';
    if (tasks.isNotEmpty && skipped == tasks.length) status = 'expired';

    final alreadyRewarded = toBool(plan['rewarded']);
    final justCompleted = status == 'completed' && !alreadyRewarded;
    final completedAt = status == 'completed'
        ? (plan['completed_at'] as String?) ?? nowIso()
        : null;

    await txn.update(
      'daily_plans',
      <String, Object?>{
        'status': status,
        'completed_at': completedAt,
        'rewarded': (alreadyRewarded || justCompleted) ? 1 : 0,
      },
      where: 'id = ?',
      whereArgs: <Object?>[planId],
    );

    return <String, Object?>{
      'status': status,
      'done': requiredDone,
      'required': requiredCount,
      'justCompleted': justCompleted,
    };
  }

  /* ================================================================== */
  /* 内部：挑剧集                                                        */
  /* ================================================================== */

  /// 挑一集候选内容（对齐后端 `chooseEpisode()` / `pickCandidates()`）。
  ///
  /// 打分规则（分数越小越优先）：
  ///   * 级别：同级 0；低于当前级「+8+级差」（降难度补充）；高于当前级
  ///     「+30+级差×2」（难度拓展，最不优先）
  ///   * 角色：命中目标角色 0；核心↔拓展差 7–8
  ///   * 时长：与目标时长每差 45 秒 +1
  ///   * 最近 7 天用过的内容 +35（避免天天同一部）
  ///   * 本次计划里已用过的 +200（基本排除）
  ///   * 非中文（纯英文）内容 +1
  ///   * 稳定伪随机扰动（[simpleHash]）让同分候选有所确定顺序
  ///
  /// 先只在本阶段及以下里挑；若一个都没有（内容库太小），放宽到全部。
  Future<_Candidate?> _chooseEpisodeTxn(
    Transaction txn, {
    required String profileId,
    required String mediaType,
    required String role,
    required int levelId,
    required int targetSec,
    required String date,
    required List<String> excludeContentIds,
  }) async {
    final rows = await txn.rawQuery(
      '''
      SELECT c.id AS content_id, c.title AS content_title, c.cover_url,
             c.level_id, c.content_role, c.language,
             e.id AS episode_id, e.title AS episode_title,
             e.duration_sec, e.cover_url AS episode_cover
      FROM contents c
      JOIN episodes e ON e.content_id = c.id AND e.status = 'active'
      WHERE c.type = ? AND c.status = 'active' AND e.duration_sec > 0
      ORDER BY c.level_id, e.sort
      ''',
      <Object?>[mediaType],
    );
    if (rows.isEmpty) return null;

    // 最近 7 天用过的内容
    final recentRows = await txn.query(
      'daily_plans',
      columns: <String>['id'],
      where: 'profile_id = ? AND plan_date >= ?',
      whereArgs: <Object?>[profileId, addDays(date, -7)],
    );
    final recentPlanIds = recentRows.map((r) => r['id'] as String).toList(growable: false);

    final recentContentIds = <String>{};
    if (recentPlanIds.isNotEmpty) {
      final placeholders = List<String>.filled(recentPlanIds.length, '?').join(', ');
      final recentTasks = await txn.rawQuery(
        'SELECT DISTINCT content_id FROM daily_tasks '
        'WHERE plan_id IN ($placeholders) AND content_id IS NOT NULL',
        <Object?>[...recentPlanIds],
      );
      for (final t in recentTasks) {
        final cid = t['content_id'] as String?;
        if (cid != null) recentContentIds.add(cid);
      }
    }

    final used = excludeContentIds.toSet();
    final scored = <_Candidate>[];

    for (final r in rows) {
      final contentId = r['content_id'] as String;
      final rowLevel = toInt(r['level_id']);
      final durationSec = toInt(r['duration_sec']);
      final contentRole = (r['content_role'] as String?) ?? 'core';
      final language = (r['language'] as String?) ?? 'zh';
      final episodeId = r['episode_id'] as String;

      var score = 0.0;
      if (rowLevel == levelId) {
        score += 0;
      } else if (rowLevel < levelId) {
        score += 8 + (levelId - rowLevel);
      } else {
        score += 30 + (rowLevel - levelId) * 2;
      }

      if (contentRole == role) {
        score += 0;
      } else if (role == 'core' && contentRole == 'expand') {
        score += 7;
      } else if (role == 'expand' && contentRole == 'core') {
        score += 8;
      }

      score += (durationSec - targetSec).abs() / 45.0;

      if (recentContentIds.contains(contentId)) score += 35;
      if (used.contains(contentId)) score += 200;
      if (language != 'zh') score += 1;
      score += (simpleHash('$profileId:$date:$mediaType:$episodeId') % 100) / 100.0;

      scored.add(
        _Candidate(
          contentId: contentId,
          contentTitle: (r['content_title'] as String?) ?? '',
          episodeId: episodeId,
          episodeTitle: (r['episode_title'] as String?) ?? '',
          durationSec: durationSec,
          coverUrl: _emptyTo(
            (r['episode_cover'] as String?) ?? '',
            (r['cover_url'] as String?) ?? '',
          ),
          levelId: rowLevel,
          contentRole: contentRole,
          score: score,
        ),
      );
    }

    scored.sort((a, b) => a.score.compareTo(b.score));

    var candidates = scored.where((c) => c.levelId <= levelId).toList(growable: false);
    if (candidates.isEmpty) candidates = scored;
    if (candidates.isEmpty) return null;

    final chosen = candidates.first;
    chosen.reason = _reasonFor(chosen, mediaType, levelId);
    return chosen;
  }

  /// 生成「为什么推这个」的说明（对齐后端 `chooseEpisode()` 的 reason）。
  String _reasonFor(_Candidate c, String mediaType, int levelId) {
    final roleName = c.contentRole == 'core' ? '核心' : '拓展';
    final kindName = mediaType == 'video' ? '动画' : '熏听';
    var reason = '$roleName$kindName · ';
    if (c.levelId == levelId) {
      reason += '当前级别';
    } else if (c.levelId < levelId) {
      reason += '降低难度补充';
    } else {
      reason += '难度拓展';
    }
    return reason;
  }

  /// 「说」环节的目标句：优先今天学过的词，否则当前级任意一个词。
  ///
  /// 对齐后端 `pickSpeakTarget()`。
  Future<_SpeakTarget?> _pickSpeakTargetTxn(
    Transaction txn,
    String profileId,
    int levelId,
  ) async {
    // 注意：单机 schema 的 `words` 表**没有** content_id / episode_id 列
    // （那是后端才有的关联字段），所以这里只取真的有列。
    final learned = await txn.rawQuery(
      '''
      SELECT w.text, w.image_url
      FROM word_progress p
      JOIN words w ON w.id = p.word_id AND w.status = 'active'
      WHERE p.profile_id = ? AND p.last_seen_at >= ?
      ORDER BY p.last_seen_at DESC
      LIMIT 1
      ''',
      <Object?>[profileId, '${addDays(logicalDate(), -1)}T00:00:00'],
    );
    if (learned.isNotEmpty) {
      final r = learned.first;
      return _SpeakTarget(
        text: (r['text'] as String?) ?? '',
        cover: (r['image_url'] as String?) ?? '',
      );
    }

    final fallback = await txn.query(
      'words',
      where: "status = 'active' AND level_id <= ?",
      whereArgs: <Object?>[levelId],
      orderBy: 'level_id DESC, text',
      limit: 1,
    );
    if (fallback.isEmpty) return null;
    final r = fallback.first;
    return _SpeakTarget(
      text: (r['text'] as String?) ?? '',
      cover: (r['image_url'] as String?) ?? '',
    );
  }

  /* ================================================================== */
  /* 内部：配额                                                          */
  /* ================================================================== */

  /// 读取家长设置（键值对）。
  Future<Map<String, String>> _settings(String profileId) async {
    final rows = await _db.query(
      'profile_settings',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
    );
    return <String, String>{
      for (final r in rows) (r['key'] as String): (r['value'] as String?) ?? '',
    };
  }

  /// 计算某孩子某媒体类型的当日配额快照（对齐后端 `quotaFor()`）。
  ///
  /// 单机版没有 `quota_rules` 表，规则从 `profile_settings` 读，键名：
  ///   * `video_daily_sec` / `video_session_sec`
  ///   * `audio_daily_sec` / `audio_session_sec`
  ///   * `quiet_start` / `quiet_end`
  ///   * `lock_mode`（`hard` / `finish_episode`）
  ///   * `require_tasks_first` / `free_play_enabled`
  ///
  /// 没配的项用文件头部的默认常量，保证「装了就能用」。
  /// 时长换算与 `remainingSec = -1` 的哨兵语义全部复用
  /// [computeQuota]，避免两套口径。
  Future<Map<String, Object?>> _quota(String profileId, String mediaType) async {
    final s = await _settings(profileId);
    final isVideo = mediaType == 'video';

    final dailySec = _settingInt(
      s,
      isVideo ? 'video_daily_sec' : 'audio_daily_sec',
      isVideo ? kDefaultVideoDailySec : kDefaultAudioDailySec,
    );
    final sessionSec = _settingInt(
      s,
      isVideo ? 'video_session_sec' : 'audio_session_sec',
      isVideo ? kDefaultVideoSessionSec : kDefaultAudioSessionSec,
    );

    final today = logicalDate();
    final usedRows = await _db.query(
      'quota_usage',
      where: 'profile_id = ? AND usage_date = ? AND media_type = ?',
      whereArgs: <Object?>[profileId, today, mediaType],
      limit: 1,
    );
    final usedSec = usedRows.isEmpty ? 0 : toInt(usedRows.first['used_sec']);

    final quietStart = _emptyTo(s['quiet_start'] ?? '', kDefaultQuietStart);
    final quietEnd = _emptyTo(s['quiet_end'] ?? '', kDefaultQuietEnd);

    // 时长计算复用纯函数，保证与 UI 侧的进度条口径一致。
    final snapshot = computeQuota(
      dailySec: dailySec,
      sessionSec: sessionSec,
      usedSec: usedSec,
      bonusSec: 0,
    );

    final result = snapshot.toJson();
    result['mediaType'] = mediaType;
    result['date'] = today;
    result['quietStart'] = quietStart;
    result['quietEnd'] = quietEnd;
    result['quietNow'] = inQuietHours(quietStart, quietEnd);
    result['isWeekend'] = isWeekend(today);
    result['lockMode'] = _emptyTo(s['lock_mode'] ?? '', 'hard');
    result['requireTasksFirst'] = flag(s['require_tasks_first']);
    // 默认允许自由播放（只有家长显式关掉才禁用）。
    result['freePlayEnabled'] = s.containsKey('free_play_enabled')
        ? flag(s['free_play_enabled'])
        : true;
    return result;
  }

  int _settingInt(Map<String, String> settings, String key, int fallback) {
    final raw = settings[key];
    if (raw == null || raw.trim().isEmpty) return fallback;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 0) return fallback;
    return parsed;
  }

  /// 今天还没完成的必做任务。
  Future<List<Map<String, Object?>>> _openRequiredTasks(String profileId) async {
    return _db.rawQuery(
      '''
      SELECT t.id, t.title_snapshot FROM daily_tasks t
      JOIN daily_plans p ON p.id = t.plan_id
      WHERE p.profile_id = ? AND p.plan_date = ?
        AND t.required = 1 AND t.status != 'completed'
      ORDER BY t.sort
      ''',
      <Object?>[profileId, logicalDate()],
    );
  }

  /* ================================================================== */
  /* 内部：播放与记账                                                    */
  /* ================================================================== */

  /// 剧集 + 内容的联表查询（对齐后端 `getEpisodeForPlay()`）。
  Future<Map<String, Object?>?> _episodeWithContent(String episodeId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT e.*, c.id AS content_id, c.title AS content_title, c.type AS media_type,
             c.cover_url AS content_cover, c.level_id AS content_level_id,
             c.content_role AS content_role, c.language AS content_language,
             c.status AS content_status
      FROM episodes e
      JOIN contents c ON c.id = e.content_id
      WHERE e.id = ?
      LIMIT 1
      ''',
      <Object?>[episodeId],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    if ((r['status'] as String?) != 'active') return null;
    if ((r['content_status'] as String?) != 'active') return null;
    return r;
  }

  Future<Map<String, Object?>?> _taskRow(String taskId) async {
    final rows = await _db.query(
      'daily_tasks',
      where: 'id = ?',
      whereArgs: <Object?>[taskId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 推进一次播放：累计配额 → 写续播/历史 → 推进任务进度。
  ///
  /// 返回**实际计入**的秒数（可能被剩余额度 / 单次上限截断，也可能是 0）。
  Future<int> _applyPlayback({
    required String profileId,
    required String episodeId,
    required String mediaType,
    String? taskId,
    required int positionSec,
    required int requestedSec,
    required int sessionSec,
  }) async {
    if (requestedSec <= 0) {
      // 没动就不记账，但仍然把进度位置存下来（用户可能在拖动进度条）。
      await _touchProgress(profileId, episodeId, positionSec);
      return 0;
    }

    final quota = await _quota(profileId, mediaType);
    final unlimited = quota['unlimited'] == true;
    final remaining = toInt(quota['remainingSec']);
    final sessionLimit = toInt(quota['sessionSec']);

    var applied = requestedSec;
    if (!unlimited) {
      final left = remaining < 0 ? 0 : remaining;
      if (applied > left) applied = left;
    }
    if (sessionLimit > 0 && sessionSec + applied > sessionLimit) {
      applied = sessionLimit - sessionSec;
      if (applied < 0) applied = 0;
    }

    final today = logicalDate();

    if (applied > 0) {
      // 累加当日用量（UPSERT 等价物：先试 UPDATE，没有再 INSERT）。
      await _db.transaction((txn) async {
        final updated = await txn.rawUpdate(
          'UPDATE quota_usage SET used_sec = used_sec + ? '
          'WHERE profile_id = ? AND usage_date = ? AND media_type = ?',
          <Object?>[applied, profileId, today, mediaType],
        );
        if (updated == 0) {
          await txn.insert(
            'quota_usage',
            <String, Object?>{
              'profile_id': profileId,
              'usage_date': today,
              'media_type': mediaType,
              'used_sec': applied,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      });
    }

    await _touchProgress(profileId, episodeId, positionSec);

    if (taskId != null && applied > 0) {
      await _advanceTask(profileId, taskId, episodeId, applied);
    }

    return applied;
  }

  /// 写续播位置与最近播放（对齐后端的 `watch_progress` / `history` UPSERT）。
  ///
  /// 进度 ≥ 95% 时标记 `completed = 1`，并且不会被后续的小进度覆盖回 0。
  Future<void> _touchProgress(
    String profileId,
    String episodeId,
    int positionSec,
  ) async {
    final epRows = await _db.query(
      'episodes',
      columns: <String>['duration_sec', 'content_id'],
      where: 'id = ?',
      whereArgs: <Object?>[episodeId],
      limit: 1,
    );
    if (epRows.isEmpty) return;
    final durationSec = toInt(epRows.first['duration_sec']);
    final contentId = (epRows.first['content_id'] as String?) ?? '';
    final now = nowIso();
    final finished = durationSec > 0 && positionSec >= durationSec * 0.95;
    final safePosition = positionSec < 0 ? 0 : positionSec;

    await _db.transaction((txn) async {
      final existing = await txn.query(
        'watch_progress',
        columns: <String>['completed'],
        where: 'profile_id = ? AND episode_id = ?',
        whereArgs: <Object?>[profileId, episodeId],
        limit: 1,
      );
      final wasCompleted = existing.isNotEmpty && toBool(existing.first['completed']);

      await txn.insert(
        'watch_progress',
        <String, Object?>{
          'profile_id': profileId,
          'episode_id': episodeId,
          'position_sec': safePosition,
          'duration_sec': durationSec,
          'completed': (wasCompleted || finished) ? 1 : 0,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      await txn.insert(
        'history',
        <String, Object?>{
          'profile_id': profileId,
          'episode_id': episodeId,
          'position_sec': safePosition,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      // 核心三遍进度 / 晋级挑战的数据源：
      // 某一集**首次**从“未看完”变为“看完”时，把它所属内容的观看次数 +1。
      // （同一集反复看不会重复计数，避免刷进度。）
      if (!wasCompleted && finished && contentId.isNotEmpty) {
        await _bumpContentView(txn, profileId, contentId, now);
      }
    });
  }

  /// 把（孩子, 内容）的观看次数 +1；没有记录就建一条。
  Future<void> _bumpContentView(
    DatabaseExecutor txn,
    String profileId,
    String contentId,
    String now,
  ) async {
    final rows = await txn.query(
      'content_progress',
      columns: <String>['view_count'],
      where: 'profile_id = ? AND content_id = ?',
      whereArgs: <Object?>[profileId, contentId],
      limit: 1,
    );
    if (rows.isEmpty) {
      await txn.insert(
        'content_progress',
        <String, Object?>{
          'profile_id': profileId,
          'content_id': contentId,
          'view_count': 1,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      await txn.rawUpdate(
        'UPDATE content_progress SET view_count = view_count + 1, updated_at = ? '
        'WHERE profile_id = ? AND content_id = ?',
        <Object?>[now, profileId, contentId],
      );
    }
  }

  /// 推进任务进度；达到阈值自动完成任务。
  ///
  /// 阈值：视频 80%、音频 80%（[kVideoThreshold] / [kAudioThreshold]）。
  /// 达到后走 [completeTask]，从而拿到星标/经验/币的完整副作用链。
  Future<void> _advanceTask(
    String profileId,
    String taskId,
    String episodeId,
    int appliedSec,
  ) async {
    final task = await _taskRow(taskId);
    if (task == null) return;
    // 任务和剧集对不上、或者已经完成了，都不再推进。
    if ((task['episode_id'] as String?) != episodeId) return;
    if ((task['status'] as String?) == 'completed') return;

    final targetSec = toInt(task['target_sec']);
    final current = toInt(task['progress_sec']);
    final next = targetSec > 0 && current + appliedSec > targetSec
        ? targetSec
        : current + appliedSec;

    await _db.transaction((txn) async {
      await txn.update(
        'daily_tasks',
        <String, Object?>{
          'progress_sec': next,
          'status': (task['status'] as String?) == 'pending'
              ? 'in_progress'
              : task['status'],
        },
        where: 'id = ?',
        whereArgs: <Object?>[taskId],
      );
    });

    final threshold =
        (task['media_type'] as String?) == 'video' ? kVideoThreshold : kAudioThreshold;
    if (targetSec > 0 && next >= targetSec * threshold) {
      await completeTask(taskId, by: 'playback');
    }
  }

  /// 加星：账本去重 + `profiles.stars` 累加（对齐后端 `awardStar()`）。
  Future<void> _awardStarTxn(
    Transaction txn,
    String profileId,
    String reason,
    String refId,
    int amount,
  ) async {
    final inserted = await txn.insert(
      'star_ledger',
      <String, Object?>{
        'id': localUid('star'),
        'profile_id': profileId,
        'reason': reason,
        'ref_id': refId,
        'amount': amount,
        'created_at': nowIso(),
      },
      // UNIQUE(profile_id, reason, ref_id) —— 已经发过就静默跳过。
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (inserted <= 0) return;

    await txn.rawUpdate(
      'UPDATE profiles SET stars = stars + ?, updated_at = ? WHERE id = ?',
      <Object?>[amount, nowIso(), profileId],
    );
  }

  /// 加经验（事务版，去重口径与 [GrowthRepo.addExp] 完全一致）。
  ///
  /// 为什么不用 [GrowthRepo.addExp]：那个方法自己开事务，嵌在当前事务里
  /// 会死锁（sqflite 的事务不可嵌套重入）。所以这里重写一份，
  /// 逻辑、去重键、升级公式都保持一致。
  Future<void> _addExpTxn(
    Transaction txn,
    String profileId,
    int amount,
    String reason,
    String refId,
  ) async {
    if (amount <= 0) return;
    final ledgerReason = 'exp_$reason';
    final dedupeKey = '${logicalDate()}::$refId';

    final exists = await txn.query(
      'coin_ledger',
      columns: <String>['id'],
      where: 'profile_id = ? AND reason = ? AND ref_id = ?',
      whereArgs: <Object?>[profileId, ledgerReason, dedupeKey],
      limit: 1,
    );
    if (exists.isNotEmpty) return;

    final house = await _ensureHouseTxn(txn, profileId);
    final newExp = toInt(house['tree_exp']) + amount;
    final rawLevel = newExp ~/ kExpPerLevel + 1;

    await txn.update(
      'growth_house',
      <String, Object?>{
        'tree_exp': newExp,
        'tree_level': rawLevel > kMaxTreeLevel ? kMaxTreeLevel : rawLevel,
        'updated_at': nowIso(),
      },
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
    );

    await txn.insert(
      'coin_ledger',
      <String, Object?>{
        'id': localUid('exp'),
        'profile_id': profileId,
        'reason': ledgerReason,
        'ref_id': dedupeKey,
        'amount': amount,
        'created_at': nowIso(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 加币（事务版，去重口径与 [GrowthRepo.addCoins] 完全一致）。
  Future<void> _addCoinsTxn(
    Transaction txn,
    String profileId,
    int amount,
    String reason,
    String refId,
  ) async {
    if (amount <= 0) return;
    final ledgerReason = 'coin_$reason';
    final dedupeKey = '${logicalDate()}::$refId';

    final exists = await txn.query(
      'coin_ledger',
      columns: <String>['id'],
      where: 'profile_id = ? AND reason = ? AND ref_id = ?',
      whereArgs: <Object?>[profileId, ledgerReason, dedupeKey],
      limit: 1,
    );
    if (exists.isNotEmpty) return;

    await _ensureHouseTxn(txn, profileId);
    await txn.rawUpdate(
      'UPDATE growth_house SET coins = coins + ?, updated_at = ? WHERE profile_id = ?',
      <Object?>[amount, nowIso(), profileId],
    );
    await txn.insert(
      'coin_ledger',
      <String, Object?>{
        'id': localUid('coin'),
        'profile_id': profileId,
        'reason': ledgerReason,
        'ref_id': dedupeKey,
        'amount': amount,
        'created_at': nowIso(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 取小屋，没有就建一条。
  Future<Map<String, Object?>> _ensureHouseTxn(
    Transaction txn,
    String profileId,
  ) async {
    final rows = await txn.query(
      'growth_house',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first;

    await txn.insert(
      'growth_house',
      <String, Object?>{
        'profile_id': profileId,
        'tree_level': 1,
        'tree_exp': 0,
        'coins': 0,
        'updated_at': nowIso(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final created = await txn.query(
      'growth_house',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    return created.first;
  }

  /// 空串回退（对齐 JS 的 `a || b`）。
  String _emptyTo(String value, String fallback) =>
      value.trim().isEmpty ? fallback : value;

  /// 保留 1 位小数（对齐 `Math.round(x * 10) / 10`）。
  double _round1(double value) => (value * 10).round() / 10;
}

/// 一集候选内容（内部用）。
class _Candidate {
  _Candidate({
    required this.contentId,
    required this.contentTitle,
    required this.episodeId,
    required this.episodeTitle,
    required this.durationSec,
    required this.coverUrl,
    required this.levelId,
    required this.contentRole,
    required this.score,
  });

  final String contentId;
  final String contentTitle;
  final String episodeId;
  final String episodeTitle;
  final int durationSec;
  final String coverUrl;
  final int levelId;
  final String contentRole;
  final double score;

  /// 由 [_chooseEpisodeTxn] 在选中后填入。
  String reason = '';
}

/// 「说」环节的目标句（内部用）。
///
/// 单机 schema 的 `words` 没有 content 关联字段，所以没有
/// contentId / episodeId，「说」任务不绑定具体剧集。
class _SpeakTarget {
  _SpeakTarget({required this.text, required this.cover});

  final String text;
  final String cover;
}

/// 一个内存里的播放会话。
class _Session {
  _Session({
    required this.profileId,
    required this.episodeId,
    required this.taskId,
    required this.mediaType,
  });

  final String profileId;
  final String episodeId;
  final String? taskId;
  final String mediaType;

  /// 本次会话已计入的秒数（用于单次上限判断）。
  int effectiveSec = 0;

  /// 上次心跳上报的位置，用来算增量。
  int lastPositionSec = 0;
}
