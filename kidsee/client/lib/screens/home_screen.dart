import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_app.dart';
import '../local/local_mode.dart';
import '../local/local_time.dart';
import '../models.dart';
import '../theme.dart';
import '../ukids_child_theme.dart';
import '../widgets.dart';
import '../widgets/today_plan_mosaic.dart';
import '../widgets/ukids_loading.dart';
import 'challenge_dialog.dart';
import 'plan_group_screen.dart';
import 'player_screen.dart';
import 'words_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _busyTask = false;
  String? _challengeShownFor;

  /// 检测到待处理晋级挑战时弹一次（同一挑战只弹一次）。
  void _maybeShowChallenge() {
    final home = AppScope.of(context).home;
    final challenge = home?.pendingChallenge;
    if (challenge == null) return;
    if (_challengeShownFor == challenge.id) return;
    _challengeShownFor = challenge.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showChallengeDialog(challenge);
    });
  }

  Future<void> _showChallengeDialog(LevelChallenge challenge) async {
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialogQ(
        challenge: challenge,
        onDecide: (accept) async {
          Navigator.of(dialogContext).pop();
          final state = AppScope.read(context);
          final profile = state.activeProfile;
          if (profile == null) return;
          try {
            // 单机：本地 level_challenges 表里把状态改成 accepted / declined，
            // 接受时同时把孩子升到 to_level_id（同一个事务）。
            await (await localApp(
              context,
            )).challenges.decide(profile.id, challenge.id, accept: accept);
            await state.loadHome();
            if (!mounted) return;
            showAppSnack(
              context,
              accept
                  ? '升级成功！进入 ${challenge.toLevelCode ?? '下一级'}'
                  : '好的，继续当前级别',
            );
          } catch (e) {
            // 处理失败：允许下次重建时重新弹（否则挑战会永远不再提示）。
            _challengeShownFor = null;
            if (mounted) showAppSnack(context, friendlyError(e), error: true);
          }
        },
      ),
    );
  }

  Future<void> _refresh() async {
    try {
      await AppScope.read(context).loadHome();
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _playTask(PlanTask task) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;

    // 「练」→ 词句库（待复习优先）；「说」→ 词句库（直接找今日目标词）
    // B1：带上 taskId，孩子真的练够/过了及格线才会回写任务完成。
    if (task.isWordTask) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          // 词汇任务进「全部」而不是「待复习」：新导入的词全是新词，
          // “待复习”是空的，孩子会以为无词可学、任务完不成。
          builder: (_) => WordsScreen(initialTab: 0, taskId: task.id),
        ),
      );
      if (mounted) {
        try {
          await state.loadHome(silent: true);
        } catch (_) {}
      }
      return;
    }
    if (task.isSpeakTask) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WordsScreen(
            initialTab: 0,
            taskId: task.id,
            targetWordText: task.targetWord,
            taskPassScore: task.passScore > 0 ? task.passScore : 60,
          ),
        ),
      );
      if (mounted) {
        try {
          await state.loadHome(silent: true);
        } catch (_) {}
      }
      return;
    }

    await openPlayer(
      context,
      profileId: profile.id,
      episodeId: task.episodeId,
      taskId: task.id,
      mediaType: task.mediaType,
      title: task.title,
    );
    if (mounted) {
      try {
        await state.loadHome(silent: true);
      } catch (_) {}
    }
  }

  /// 点卡片内容：把这一组从第一条开始按顺序播。
  Future<void> _playGroup(PlanGroup group) => _playGroupFrom(group, group.lead);

  /// 从组里指定的那一条开始播，队列 = 整组。
  ///
  /// 队列交给播放器后，播完会自动接下一集；退出播放回到列表页
  /// （因为播放页是从列表页 push 上去的）。
  Future<void> _playGroupFrom(PlanGroup group, PlanTask start) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;

    // 词汇 / 开口有自己的练习页，不排进观影队列。
    if (start.isWordTask || start.isSpeakTask) {
      await _playTask(start);
      return;
    }

    final queue = <Episode>[
      for (final t in group.tasks)
        if (t.episodeId.isNotEmpty)
          Episode(
            id: t.episodeId,
            title: t.title,
            durationSec: t.targetSec,
            coverUrl: t.coverUrl,
            progressSec: t.progressSec,
            completed: t.done,
            mediaType: t.mediaType,
          ),
    ];
    if (queue.isEmpty) return;
    await openPlayer(
      context,
      profileId: profile.id,
      episodeId: start.episodeId.isNotEmpty ? start.episodeId : queue.first.id,
      taskId: start.id,
      mediaType: start.mediaType,
      title: start.title,
      queue: queue,
    );
    if (mounted) {
      try {
        await state.loadHome(silent: true);
      } catch (_) {}
    }
  }

  /// 点标题行：进这一组的列表页。
  Future<void> _openGroup(PlanGroup group) async {
    final state = AppScope.read(context);
    if (state.activeProfile == null) return;
    final lead = group.lead;
    // 词汇 / 开口没有"列表"，直接进练习页。
    if (lead.isWordTask || lead.isSpeakTask) {
      await _playTask(lead);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanGroupScreen(
          group: group,
          onPlay: (task) => _playGroupFrom(group, task),
        ),
      ),
    );
    if (mounted) {
      try {
        await state.loadHome(silent: true);
      } catch (_) {}
    }
  }

  Future<void> _swapTask(PlanTask task) async {
    if (_busyTask) return;
    final ok = await showConfirmDialog(
      context,
      title: '换一个内容？',
      message: '每位孩子每天最多换 3 次。换掉后今天还是要完成同样长度的${mediaLabel(task.mediaType)}。',
      confirmLabel: '换一个',
    );
    if (!ok || !mounted) return;
    setState(() => _busyTask = true);
    try {
      // 单机：换任务直接作用在本地 daily_tasks 上。
      // 换完重新读一次计划，拿回被换掉的那条任务（UI 要展示它的新标题）。
      final PlanTask? newTask = await _swapTaskLocally(task);
      if (!mounted) return;
      await AppScope.read(context).loadHome(silent: true);
      if (mounted) {
        showAppSnack(
          context,
          newTask == null ? '已经换好了' : '换成了「${newTask.title}」',
        );
      }
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyTask = false);
    }
  }

  /// 单机版换任务：本地 [PlanRepo.swapTask] 成功后，重新读一遍今天的计划，
  /// 找出这条任务现在变成了什么。
  Future<PlanTask?> _swapTaskLocally(PlanTask task) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return null;
    final data = await LocalApp.instance();
    final swapped = await data.plans.swapTask(task.id);
    if (!swapped) return null;
    final plan = await data.plans.todayPlan(profile.id, logicalDate());
    if (plan == null) return null;
    final tasks = (plan['tasks'] as List<Object?>? ?? const <Object?>[]);
    for (final t in tasks) {
      final m = Map<String, dynamic>.from(t as Map);
      if (asString(m['id']) == task.id) return PlanTask.fromJson(m);
    }
    return null;
  }

  Future<void> _regeneratePlan() async {
    if (_busyTask) return;
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '重新生成今天的计划',
      message: '会按当前级别重新挑一轮内容，每天最多重新生成 2 次。已完成的记录不会丢失。',
      confirmLabel: '重新生成',
    );
    if (!ok || !mounted) return;
    setState(() => _busyTask = true);
    try {
      // 单机：删掉今天的计划后重新生成一份（已完成的记录不丢，因为
      // 星标 / 经验 / 币都在各自的账本表里，不在计划头上）。
      await _regeneratePlanLocally(profile);
      await state.loadHome(silent: true);
      if (mounted) showAppSnack(context, '今天的新计划准备好啦');
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyTask = false);
    }
  }

  /// 单机版重新生成计划：把今天的计划连同任务一起清掉，再 `ensurePlan` 重建。
  ///
  /// 已完成任务带来的星标 / 经验 / 币都已经进了各自的账本表，
  /// 所以这里只删 `daily_plans` / `daily_tasks`，成长数据不会回退。
  Future<void> _regeneratePlanLocally(Profile profile) async {
    final data = await LocalApp.instance();
    final date = logicalDate();
    final existing = await data.planOf(profile.id, date);
    final planId = asString(existing?['id']);
    if (planId.isNotEmpty) {
      await data.db.transaction((txn) async {
        await txn.delete(
          'daily_tasks',
          where: 'plan_id = ?',
          whereArgs: <Object?>[planId],
        );
        await txn.delete(
          'daily_plans',
          where: 'id = ?',
          whereArgs: <Object?>[planId],
        );
      });
    }
    await data.todayPlan(profile.currentLevelId, profile.id, date);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final home = state.home;
    if (home != null) _maybeShowChallenge();
    if (state.homeLoading && home == null) {
      // 儿童模式加载动画（Lottie「Walking Orange」）。
      return Container(
        color: UkidsChildColors.bg,
        child: const UkidsLoading(),
      );
    }
    if (home == null) {
      return PageFrame(
        child: Center(
          child: ErrorView(
            message: state.homeError ?? '还没有加载到今天的计划',
            onRetry: _refresh,
          ),
        ),
      );
    }
    // 原版今日页：固定画布 + 横向滑动卡片，无垂直滚动、无额外卡片。
    return Container(
      color: UkidsChildColors.bg,
      child: RefreshIndicator(
        onRefresh: _refresh,
        color: UkidsChildColors.brand,
        // 原版今日页是固定画布，没有垂直滚动，但 RefreshIndicator
        // 必须挂在一个可滚动子级上才收得到下拉手势 —— 之前直接套 Column，
        // 下拉永远是死的。这里用 AlwaysScrollable + minHeight：
        // 内容不满一屏也不会真的滚起来，只是让刷新手势能用。
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
            // ── 原版 `childHomeItemTitleLayout`（Today + 进度）────
            // 真机实测（px ÷ 3.5 = dp）：
            //   Today  x=51.1..88.3  y=92..108
            //   进度   x=95.1..346   宽 250.9
            Padding(
              padding: const EdgeInsets.only(
                left: UkidsChildSize.avatarLeft,
                bottom: 4,
              ),
              child: SizedBox(
                height: UkidsChildSize.titleRowHeight,
                child: Row(
                  children: [
                    const Text(
                      'Today',
                      style: TextStyle(
                        fontSize: UkidsChildType.cardTitle,
                        fontWeight: FontWeight.w700,
                        fontFamily: UkidsChildFont.bold,
                        color: UkidsChildColors.ink,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(width: 6.8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: UkidsChildSize.studyProgressWidth,
                          ),
                          child: _StudyProgress(
                            quota: home.quota,
                            plan: home.plan,
                          ),
                        ),
                      ),
                    ),
                    // 重新生成：下拉已经有 RefreshIndicator 负责刷新，
                    // 这里只留一个「换一批」，避免两个 ↻ 图标并排看着像重复。
                    _TitleRowButton(
                      tooltip: '换一批计划',
                      icon: Icons.autorenew_rounded,
                      onTap: _busyTask ? null : _regeneratePlan,
                    ),
                  ],
                ),
              ),
            ),

            // ── 今日计划卡片（固定高度，横向滑动）───────────────
            // 原版 `childHomeItemRecycle`：RecyclerView 横向，
            // 卡片是固定尺寸（206.6×182.2），不是铺满剩余高度。
            if (home.plan.tasks.isNotEmpty)
              TodayPlanMosaic(
                groups: PlanGroup.fromTasks(home.plan.tasks),
                busy: _busyTask,
                onOpenGroup: _openGroup,
                onPlayGroup: _playGroup,
                onSwap: _swapTask,
              ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 标题行右侧的紧凑图标按钮。
///
/// 标题行只有 21.1dp 高，不能用 `IconButton`（最小 48dp 会撑破）。
class _TitleRowButton extends StatelessWidget {
  const _TitleRowButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: UkidsChildSize.titleRowHeight,
          height: UkidsChildSize.titleRowHeight,
          child: Icon(
            icon,
            size: 15,
            color: UkidsChildColors.inkSoft,
          ),
        ),
      ),
    );
  }
}

/// 今日页标题行右侧的学习进度。
///
/// 原版结构（`childTodayStudyProgress`）：
/// ```
/// [今日有效看0/15分钟，有效听0/30分钟]  [进度条 20.9×4.8]  [0%]
/// ```
class _StudyProgress extends StatelessWidget {
  const _StudyProgress({required this.quota, required this.plan});

  final QuotaPair quota;
  final DailyPlan plan;

  @override
  Widget build(BuildContext context) {
    // 百分比：优先用计划的完成度。
    final pct = plan.requiredCount == 0
        ? 0
        : (plan.requiredDone * 100 / plan.requiredCount).round();

    // Quota 的字段：`usedSec`（已用秒）/ `dailyMin`（每日额度分钟）
    final videoUsed = (quota.video.usedSec / 60).floor();
    final videoLimit = quota.video.dailyMin;
    final audioUsed = (quota.audio.usedSec / 60).floor();
    final audioLimit = quota.audio.dailyMin;

    return Row(
      children: [
        Expanded(
          child: Text(
            '今日有效看$videoUsed/$videoLimit分钟，有效听$audioUsed/$audioLimit分钟',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: UkidsChildType.cardSubtitle,
              color: UkidsChildColors.inkSoft,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 8),
        // 进度条 20.9×4.8dp（轨道灰 #D9D9D9，实测 `todayStudyProgressView`）
        Container(
          width: UkidsChildSize.progressBarWidth,
          height: UkidsChildSize.progressBarHeight,
          decoration: BoxDecoration(
            color: const Color(0xFFD9D9D9),
            borderRadius: BorderRadius.circular(3),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: (pct / 100).clamp(0.0, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: UkidsChildColors.brand,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '$pct%',
          style: const TextStyle(
            fontSize: UkidsChildType.cardSubtitle,
            color: UkidsChildColors.inkSoft,
            height: 1.0,
          ),
        ),
      ],
    );
  }
}
