import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_app.dart';
import '../local/local_mode.dart';
import '../local/local_time.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'content_detail_screen.dart';
import 'challenge_dialog.dart';
import 'growth_screen.dart';
import 'house_screen.dart';
import 'learning_report_screen.dart';
import 'me_screen.dart';
import 'player_screen.dart';
import 'playlist_screen.dart';
import 'words_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _busyTask = false;
  bool _reminderDismissed = false;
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
            await (await localApp(context)).challenges.decide(
              profile.id,
              challenge.id,
              accept: accept,
            );
            await state.loadHome();
            if (!mounted) return;
            showAppSnack(
              context,
              accept ? '升级成功！进入 ${challenge.toLevelCode ?? '下一级'}' : '好的，继续当前级别',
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

  bool get _reminderDue {
    if (_reminderDismissed) return false;
    final settings = AppScope.of(context).familySettings;
    final raw = asString(settings['daily_reminder']);
    final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(raw);
    if (match == null) return false;
    final now = DateTime.now();
    final target = DateTime(
      now.year,
      now.month,
      now.day,
      int.tryParse(match.group(1)!) ?? 19,
      int.tryParse(match.group(2)!) ?? 30,
    );
    return !now.isBefore(target);
  }

  Future<void> _playFirstPending() async {
    final home = AppScope.read(context).home;
    if (home == null) return;
    for (final task in home.plan.tasks) {
      if (!task.done) {
        await _playTask(task);
        return;
      }
    }
    await _refresh();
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

  Future<void> _playContinue(ContinueItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    await openPlayer(
      context,
      profileId: profile.id,
      episodeId: item.episodeId,
      mediaType: item.mediaType,
      title: item.episodeTitle,
    );
    if (mounted) {
      try {
        await AppScope.read(context).loadHome(silent: true);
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

  void _openWords() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WordsScreen()));
  }

  void _openHouse() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HouseScreen()));
  }

  void _openLearningReport() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LearningReportScreen()));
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
        await txn.delete('daily_tasks', where: 'plan_id = ?', whereArgs: <Object?>[planId]);
        await txn.delete('daily_plans', where: 'id = ?', whereArgs: <Object?>[planId]);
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
      return const PageFrame(child: Center(child: LoadingView()));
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
    final r = Responsive.of(context);
    // 宽屏两栏（左今日计划 / 右播单与提醒）。阈值用 useTwoPane（840dp）
    // 而不是原来的 1120：平板横竖屏一直等到 1120 才变两栏，
    // 中间 600–1119 全在堆单列。
    final wide = r.useTwoPane;
    final pendingTasks = home.plan.tasks.where((task) => !task.done).length;
    final showReminder =
        _reminderDue && !home.plan.completed && pendingTasks > 0;
    final hasPlaylists = home.playlists.isNotEmpty;
    return PageFrame(
      padded: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        color: context.palette.success,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            r.pagePadding,
            wide ? 28 : 18,
            r.pagePadding,
            36,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _HomeHeader(
                home: home,
                onRefresh: _refresh,
                onRegenerate: _regeneratePlan,
              ),
              if (showReminder) ...[
                const SizedBox(height: 14),
                _DailyReminderBanner(
                  pendingTasks: pendingTasks,
                  onStart: _playFirstPending,
                  onDismiss: () => setState(() => _reminderDismissed = true),
                ),
              ],
              const SizedBox(height: 22),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 13,
                      child: Column(
                        children: [
                          _TodayPlanCard(
                            home: home,
                            busy: _busyTask,
                            onPlay: _playTask,
                            onSwap: _swapTask,
                            onRegenerate: _regeneratePlan,
                          ),
                          if (home.continueItem != null) ...[
                            const SizedBox(height: 18),
                            _ContinueCard(
                              item: home.continueItem!,
                              onPlay: () => _playContinue(home.continueItem!),
                            ),
                          ],
                          if (hasPlaylists) ...[
                            const SizedBox(height: 18),
                            _PlaylistSection(
                              playlists: home.playlists,
                              homePlaylist: home.homePlaylist,
                              onOpen: _openPlaylist,
                            ),
                          ],
                          const SizedBox(height: 18),
                          _RecommendationSection(
                            items: home.recommendations,
                            onOpen: (item) => _openContent(context, item),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 8,
                      child: Column(
                        children: [
                          _QuotaCard(pair: home.quota),
                          const SizedBox(height: 18),
                          _GrowthEntryCard(
                            onOpenHouse: _openHouse,
                            onOpenReport: _openLearningReport,
                          ),
                          if (home.wordStats != null) ...[
                            const SizedBox(height: 18),
                            _WordStatsCard(stats: home.wordStats!, onOpen: _openWords),
                          ],
                          const SizedBox(height: 18),
                          _LevelProgressCard(home: home),
                          const SizedBox(height: 18),
                          _RhythmCard(home: home),
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                _TodayPlanCard(
                  home: home,
                  busy: _busyTask,
                  onPlay: _playTask,
                  onSwap: _swapTask,
                  onRegenerate: _regeneratePlan,
                ),
                const SizedBox(height: 16),
                _QuotaCard(pair: home.quota),
                const SizedBox(height: 16),
                _GrowthEntryCard(
                  onOpenHouse: _openHouse,
                  onOpenReport: _openLearningReport,
                ),
                if (home.wordStats != null) ...[
                  const SizedBox(height: 16),
                  _WordStatsCard(stats: home.wordStats!, onOpen: _openWords),
                ],
                if (home.continueItem != null) ...[
                  const SizedBox(height: 16),
                  _ContinueCard(
                    item: home.continueItem!,
                    onPlay: () => _playContinue(home.continueItem!),
                  ),
                ],
                if (hasPlaylists) ...[
                  const SizedBox(height: 18),
                  _PlaylistSection(
                    playlists: home.playlists,
                    homePlaylist: home.homePlaylist,
                    onOpen: _openPlaylist,
                  ),
                ],
                const SizedBox(height: 16),
                _LevelProgressCard(home: home),
                const SizedBox(height: 16),
                _RhythmCard(home: home),
                const SizedBox(height: 20),
                _RecommendationSection(
                  items: home.recommendations,
                  onOpen: (item) => _openContent(context, item),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openContent(BuildContext context, ContentItem item) {
    final profile = AppScope.read(context).activeProfile;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentDetailScreen(
          contentId: item.id,
          profileId: profile?.id,
          initial: item,
        ),
      ),
    );
  }

  Future<void> _openPlaylist(PlaylistSummary playlist) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlaylistDetailScreen(
          playlistId: playlist.id,
          profileId: profile.id,
          initial: playlist,
        ),
      ),
    );
    if (mounted) {
      try {
        await state.loadHome(silent: true);
      } catch (_) {}
    }
  }
}

class _DailyReminderBanner extends StatelessWidget {
  const _DailyReminderBanner({
    required this.pendingTasks,
    required this.onStart,
    required this.onDismiss,
  });

  final int pendingTasks;
  final VoidCallback onStart;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      // 提醒卡底色/描边走色板：写死浅黄会在深色主题下变成刺眼的白卡。
      color: context.palette.warningSurface,
      border: Border.all(color: context.palette.warningBorder),
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: context.palette.accent.withValues(alpha: 0.20),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.notifications_active_rounded,
              color: context.palette.brandPrimary,
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('今天的计划还没完成', style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  '还剩 $pendingTasks 项。和孩子一起完成，比追进度更重要。',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: onStart, child: const Text('继续')),
          IconButton(
            tooltip: '今天先不提醒',
            onPressed: onDismiss,
            icon: Icon(
              Icons.close_rounded,
              size: 19,
              color: context.palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistSection extends StatelessWidget {
  const _PlaylistSection({
    required this.playlists,
    required this.homePlaylist,
    required this.onOpen,
  });

  final List<PlaylistSummary> playlists;
  final PlaylistSummary? homePlaylist;
  final Future<void> Function(PlaylistSummary playlist) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final homeId = homePlaylist?.id ?? '';
    final others = playlists.where((p) => p.id != homeId).toList();
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: context.palette.brandPrimary,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.queue_music_rounded,
                  color: context.palette.accent,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('家庭播单', style: theme.textTheme.titleLarge),
                    Text('家长整理好的连续播放清单', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
            ],
          ),
          if (homePlaylist != null) ...[
            const SizedBox(height: 12),
            TvFocus(
              borderRadius: 18,
              onTap: () => onOpen(homePlaylist!),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF244E3B), Color(0xFF3F7059)],
                  ),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 88,
                        height: 62,
                        child: NetworkCover(
                          url: homePlaylist!.coverUrl,
                          radius: 12,
                          icon: Icons.queue_music_rounded,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '今天的固定播单',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: context.palette.accent,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            homePlaylist!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${homePlaylist!.itemCount} 集 · ${durationLabel(homePlaylist!.totalDurationSec)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.play_circle_fill_rounded,
                      color: context.palette.accent,
                      size: 34,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (others.isNotEmpty) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = constraints.maxWidth >= 620
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final playlist in others)
                      SizedBox(
                        width: cardWidth,
                        child: TvFocus(
                          borderRadius: 16,
                          onTap: () => onOpen(playlist),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: context.palette.surfaceSecondary,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: context.palette.borderDefault),
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 64,
                                  height: 48,
                                  child: NetworkCover(
                                    url: playlist.coverUrl,
                                    radius: 10,
                                    icon: Icons.queue_music_rounded,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        playlist.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      Text(
                                        '${playlist.itemCount} 集 · ${durationLabel(playlist.totalDurationSec)}',
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: context.palette.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.home,
    required this.onRefresh,
    required this.onRegenerate,
  });
  final HomeData home;
  final Future<void> Function() onRefresh;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = home.profile;
    // 用 MediaQuery 而不是 LayoutBuilder：
    // _HomeHeader 在 Column 里，拿不到有限高度约束，
    // LayoutBuilder 会得到 100000 的高度导致内部 Row 溢出。
    final w = MediaQuery.sizeOf(context).width;
    // 380 / 300 是极窄场景（手表、分屏一半）的保护阈值，不是布局档位：
    // 低于它连续天数和日期 Pill 会把标题挤掉，所以按宽度逐个收掉。
    // 它远低于 compact 的 600dp，因此**刻意不接 Responsive**。
    final showStreak = home.streak > 0 && w >= 380;
    final showDatePill = w >= 300;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _ProfileMenuButton(home: home),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${greeting()}，${profile.name}',
                style: theme.textTheme.headlineMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              // 用 Wrap 代替 Row：Pill 内部是 Row(min)+Flexible，
              // 父级约束不足时会算出 0 宽度并溢出。Wrap 会自然换行。
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  Pill(
                    label: '${home.level.code} · ${home.level.name}',
                    icon: Icons.stairs_rounded,
                    compact: true,
                  ),
                  if (showDatePill)
                    Pill(
                      label: dateLabel(home.plan.date),
                      color: context.palette.textSecondary,
                      icon: Icons.today_rounded,
                      compact: true,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (showStreak) ...[
          const SizedBox(width: 6),
          _StreakBadge(days: home.streak),
        ],
        IconButton(
          tooltip: '刷新',
          onPressed: () => onRefresh(),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    );
  }
}

/// 「连续 N 天」徽章。用最小宽度约束，不参与撑宽父级。
class _StreakBadge extends StatelessWidget {
  const _StreakBadge({required this.days});
  final int days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.celebrateSoft, AppColors.celebrateStrong],
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.local_fire_department_rounded,
            color: context.palette.dataGoldStrong,
            size: 17,
          ),
          const SizedBox(width: 3),
          Text(
            '$days天',
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.labelMedium?.copyWith(
              color: context.palette.dataGoldStrong,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileMenuButton extends StatelessWidget {
  const _ProfileMenuButton({required this.home});
  final HomeData home;

  @override
  Widget build(BuildContext context) {
    final profile = home.profile;
    return PopupMenuButton<String>(
      tooltip: '更多',
      offset: const Offset(0, 56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (value) {
        final state = AppScope.read(context);
        switch (value) {
          case 'words':
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WordsScreen()));
            break;
          case 'growth':
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GrowthScreen()));
            break;
          case 'me':
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MeScreen()));
            break;
          case 'switch':
            state.switchProfile();
            break;
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          value: 'words',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.abc_rounded, color: context.palette.brandPrimary),
            title: const Text('词句库'),
          ),
        ),
        PopupMenuItem<String>(
          value: 'growth',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.directions_run_rounded, color: context.palette.brandPrimary),
            title: const Text('成长'),
          ),
        ),
        PopupMenuItem<String>(
          value: 'me',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.face_rounded, color: context.palette.brandPrimary),
            title: const Text('我的'),
          ),
        ),
        PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'switch',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.switch_account_rounded, color: context.palette.textSecondary),
            title: const Text('切换孩子'),
          ),
        ),
      ],
      child: CircleAvatar(
        radius: 27,
        backgroundColor: profile.color.withValues(alpha: 0.2),
        child: Text(profile.avatar, style: const TextStyle(fontSize: 28)),
      ),
    );
  }
}

class _TodayPlanCard extends StatelessWidget {
  const _TodayPlanCard({
    required this.home,
    required this.busy,
    required this.onPlay,
    required this.onSwap,
    required this.onRegenerate,
  });

  final HomeData home;
  final bool busy;
  final Future<void> Function(PlanTask) onPlay;
  final Future<void> Function(PlanTask) onSwap;
  final VoidCallback onRegenerate;

  /// 是否有可用内容（推荐/续播任一非空）—— 用于区分“没内容”与“任务已生成完”。
  bool get _hasAnyContent =>
      home.recommendations.isNotEmpty ||
      home.continueItem != null ||
      home.plan.tasks.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = home.plan;
    final tasks = plan.tasks;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      context.palette.accent,
                      context.palette.isDark
                          ? const Color(0xFFB8862A)
                          : const Color(0xFFFFDB8A),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  Icons.wb_sunny_rounded,
                  color: context.palette.dataGoldStrong,
                  size: 25,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('今天的成长计划', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 2),
                    Text(
                      plan.requiredDone >= plan.requiredCount &&
                              plan.requiredCount > 0
                          ? '核心任务全部完成，今天做得刚刚好'
                          : '完成 ${plan.requiredCount} 项核心任务即可收工',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Pill(
                label: plan.completed
                    ? '今日完成'
                    : plan.requiredDone > 0
                    ? '进行中'
                    : '待开始',
                color: plan.completed ? context.palette.success : context.palette.textSecondary,
                compact: true,
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: '重新生成',
                onPressed: busy ? null : onRegenerate,
                icon: const Icon(Icons.autorenew_rounded, size: 21),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: AppProgressBar(
                  value: plan.requiredCount == 0
                      ? 1
                      : plan.requiredDone / plan.requiredCount,
                  height: 9,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${plan.requiredDone}/${plan.requiredCount}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: context.palette.brandPrimary,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (tasks.isEmpty)
            (_hasAnyContent
                ? EmptyState(
                    title: '今天的任务已经生成完了',
                    message: '点右上角「重新生成」可以换个安排。',
                    icon: Icons.auto_awesome_outlined,
                    action: FilledButton.icon(
                      onPressed: onRegenerate,
                      icon: const Icon(Icons.autorenew_rounded, size: 18),
                      label: const Text('重新生成'),
                    ),
                  )
                : const EmptyState(
                    title: '还没有可用内容',
                    message: '请家长在「家长中心 → 我的 → 资源库」导入资源后，\n系统才会为孩子生成今天的学习任务。',
                    icon: Icons.video_library_outlined,
                  ))
          else
            ...tasks.map(
              (task) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _TaskTile(
                  task: task,
                  busy: busy,
                  onPlay: () => onPlay(task),
                  onSwap: () => onSwap(task),
                ),
              ),
            ),
          if (tasks.isNotEmpty) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: context.palette.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '动画看满 80%、音频听满 80% 即算完成；重复观看仍会累计当前级别进度。',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.task,
    required this.busy,
    required this.onPlay,
    required this.onSwap,
  });

  final PlanTask task;
  final bool busy;
  final VoidCallback onPlay;
  final VoidCallback onSwap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = task.isWordTask
        ? context.palette.categoryPurple
        : task.isSpeakTask
            ? context.palette.error
            : mediaColor(task.mediaType);
    final done = task.done;
    final icon = task.isWordTask
        ? Icons.abc_rounded
        : task.isSpeakTask
            ? Icons.mic_rounded
            : mediaIcon(task.mediaType);
    final actionIcon = done
        ? Icons.replay_rounded
        : task.isMediaTask
            ? Icons.play_arrow_rounded
            : Icons.arrow_forward_rounded;
    final subtitle = task.isWordTask
        ? (done ? '已完成 · 练习了 ${task.wordCount} 个词' : '${task.wordCount} 个词 · 点开开始练')
        : task.isSpeakTask
            ? (done ? '已完成' : '读完自动打分，${task.passScore} 分以上算通过')
            : (done
                ? '已完成 · 目标 ${durationLabel(task.targetSec)}'
                : '目标 ${durationLabel(task.targetSec)} · ${task.progressPct}%');
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: done
            ? context.palette.brandSubtle
            : color.withValues(alpha: 0.065),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: done
              ? context.palette.success.withValues(alpha: 0.45)
              : color.withValues(alpha: 0.16),
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: SizedBox(
              width: 66,
              height: 54,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (task.coverUrl.isEmpty)
                    Container(
                      color: color.withValues(alpha: 0.18),
                      alignment: Alignment.center,
                      child: Icon(icon, color: color, size: 26),
                    )
                  else
                    NetworkCover(
                      url: task.coverUrl,
                      radius: 13,
                      icon: icon,
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      color: Colors.black.withValues(alpha: 0.38),
                      child: Text(
                        task.kindLabel,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Pill(
                      label: roleLabel(task.role),
                      color: task.required ? context.palette.brandPrimary : context.palette.categoryPurple,
                      compact: true,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        task.title,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Icon(
                      done
                          ? Icons.check_circle_rounded
                          : task.isMediaTask
                              ? Icons.timelapse_rounded
                              : icon,
                      size: 15,
                      color: done ? context.palette.success : context.palette.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
                if (!done && task.isMediaTask && task.progressPct > 0) ...[
                  const SizedBox(height: 6),
                  AppProgressBar(
                    value: task.progressPct / 100,
                    height: 4,
                    color: color,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (!done && task.isMediaTask && task.canSwap)
            IconButton(
              tooltip: '换一个',
              onPressed: busy ? null : onSwap,
              icon: const Icon(Icons.swap_horiz_rounded, size: 21),
            ),
          const SizedBox(width: 2),
          TvFocus(
            borderRadius: 14,
            onTap: onPlay,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: done ? context.palette.brandPrimary : color,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                actionIcon,
                color: done ? context.palette.onBrandPrimary : context.palette.textPrimary,
                size: 25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 今日页的成长入口：小屋 + 启蒙报告。
/// 孩子每天开首页就能看到，比藏在「我的」里更容易形成习惯。
class _GrowthEntryCard extends StatelessWidget {
  const _GrowthEntryCard({required this.onOpenHouse, required this.onOpenReport});

  final VoidCallback onOpenHouse;
  final VoidCallback onOpenReport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('我的成长', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _EntryButton(
                  icon: Icons.park_rounded,
                  label: '成长小屋',
                  color: context.palette.brandPrimary,
                  onTap: onOpenHouse,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _EntryButton(
                  icon: Icons.insights_rounded,
                  label: '启蒙报告',
                  color: context.palette.categoryPurple,
                  onTap: onOpenReport,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EntryButton extends StatelessWidget {
  const _EntryButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 14,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WordStatsCard extends StatelessWidget {
  const _WordStatsCard({required this.stats, required this.onOpen});
  final WordStats stats;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('我的词汇', style: theme.textTheme.titleLarge),
              const Spacer(),
              TextButton(
                onPressed: onOpen,
                child: const Text('词句库'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _MiniStat(
                  value: '${stats.learning}',
                  label: '学习中',
                  color: context.palette.categoryPurple,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  value: '${stats.mastered}',
                  label: '已掌握',
                  color: context.palette.brandPrimary,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  value: '${stats.due}',
                  label: '待复习',
                  color: context.palette.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AppProgressBar(value: stats.masteredPct, height: 8),
          const SizedBox(height: 6),
          Text(
            stats.due > 0
                ? '今天有 ${stats.due} 个词等你复习'
                : '当前级别共 ${stats.total} 个词',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label, required this.color});
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.headlineSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w900,
          ),
        ),
        Text(label, style: theme.textTheme.labelSmall),
      ],
    );
  }
}

class _QuotaCard extends StatelessWidget {
  const _QuotaCard({required this.pair});
  final QuotaPair pair;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('今天的时间额度', style: theme.textTheme.titleLarge),
              const Spacer(),
              Pill(
                label: '按有效观看计时',
                color: context.palette.textSecondary,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _QuotaRow(quota: pair.video),
          const SizedBox(height: 14),
          _QuotaRow(quota: pair.audio),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: context.palette.surfaceSecondary,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: context.palette.textSecondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '视频和音频分开计算。暂停或切到后台不会继续计时。',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuotaRow extends StatelessWidget {
  const _QuotaRow({required this.quota});
  final Quota quota;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = mediaColor(quota.mediaType);
    final unlimited = quota.unlimited;
    final usedMin = quota.usedSec / 60;
    final allowanceMin = (quota.dailySec + quota.bonusSec) / 60;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                mediaIcon(quota.mediaType),
                size: 17,
                color: context.palette.textPrimary,
              ),
            ),
            const SizedBox(width: 9),
            Text(quota.label, style: theme.textTheme.titleSmall),
            const Spacer(),
            Text(
              unlimited
                  ? '不限时'
                  : '还剩 ${quotaRemainingLabel(quota.remainingSec)}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: unlimited || quota.remainingSec > 0
                    ? context.palette.brandPrimary
                    : context.palette.error,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        AppProgressBar(value: quota.progress, color: color, height: 7),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: Text(
                unlimited
                    ? '已用 ${minutesLabel(usedMin)}'
                    : '已用 ${minutesLabel(usedMin)} / ${minutesLabel(allowanceMin)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall,
              ),
            ),
            if (!unlimited)
              Text(
                '单次 ${(quota.sessionSec / 60).round()} 分钟',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall,
              ),
          ],
        ),
      ],
    );
  }
}

class _LevelProgressCard extends StatelessWidget {
  const _LevelProgressCard({required this.home});
  final HomeData home;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = home.progress;
    final level = home.level;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('本级别成长', style: theme.textTheme.titleLarge),
              const Spacer(),
              Pill(
                label: level.code,
                color: stageColor(level.stage),
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              ProgressRing(
                value: progress.percent / 100,
                size: 92,
                stroke: 9,
                color: stageColor(level.stage),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${progress.percent}%',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text('完成度', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(level.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      '核心内容每部看/听 3 次计为熟练。当前 ${progress.views}/${progress.targetViews} 次。',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 9),
                    Text(
                      level.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (home.nextLevel != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.flag_rounded,
                  size: 16,
                  color: stageColor(home.nextLevel!.stage),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '下一站 ${home.nextLevel!.code} · ${home.nextLevel!.name}',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
                Text(
                  '${progress.percent >= 100 ? '已达标' : '还差 ${progress.targetViews - progress.views} 次'}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: context.palette.success,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RhythmCard extends StatelessWidget {
  const _RhythmCard({required this.home});
  final HomeData home;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final level = home.level;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('这个阶段的小目标', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  value: '${level.targetVideoMin}′',
                  label: '每日动画参考',
                  icon: Icons.ondemand_video_rounded,
                  color: AppColors.chartVideo,
                  compact: true,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  value: '${level.targetAudioMin}′',
                  label: '每日熏听参考',
                  icon: Icons.headphones_rounded,
                  color: context.palette.categoryPurple,
                  compact: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  value: '${level.wordTarget}',
                  label: '阶段词量',
                  icon: Icons.abc_rounded,
                  color: context.palette.brandPrimary,
                  compact: true,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  value: '${level.hoursTarget}h',
                  label: '累计输入',
                  icon: Icons.schedule_rounded,
                  color: context.palette.success,
                  compact: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '参考目标来自公开分级信息，仅作家庭节奏参考；以孩子的状态为准，不追进度。',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.item, required this.onPlay});
  final ContinueItem item;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TvFocus(
      borderRadius: 24,
      onTap: onPlay,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF244E3B), Color(0xFF3F7059)],
          ),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: context.palette.brandPrimary.withValues(alpha: 0.25),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                width: 108,
                height: 74,
                child: NetworkCover(
                  url: item.coverUrl,
                  radius: 16,
                  icon: mediaIcon(item.mediaType),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '接着上次继续',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: context.palette.accent,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.episodeTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: AppProgressBar(
                          value: item.progress,
                          height: 4,
                          color: context.palette.accent,
                          background: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${minutesLabel(item.positionSec / 60)} / ${minutesLabel(item.durationSec / 60)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: context.palette.accent,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                color: context.palette.textPrimary,
                size: 28,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecommendationSection extends StatelessWidget {
  const _RecommendationSection({required this.items, required this.onOpen});
  final List<ContentItem> items;
  final ValueChanged<ContentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '也许你会喜欢',
            subtitle: '按当前级别和最近观看挑的，今天看过的不会重复出现',
            icon: Icons.auto_awesome_rounded,
            action: Text(
              '${items.length} 个',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 214,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) => SizedBox(
                width: 158,
                child: _MiniContentCard(
                  item: items[index],
                  onTap: () => onOpen(items[index]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniContentCard extends StatelessWidget {
  const _MiniContentCard({required this.item, required this.onTap});
  final ContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TvFocus(
      borderRadius: 18,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1.35,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NetworkCover(
                  url: item.coverUrl,
                  radius: 16,
                  icon: mediaIcon(item.type),
                ),
                Positioned(
                  left: 8,
                  top: 8,
                  child: Pill(
                    label: item.levelCode,
                    color: item.isVideo
                        ? context.palette.dataGoldStrong
                        : context.palette.categoryPurple,
                    // 封面浮标：底色必须是不透明表面色。
                    background: context.palette.surfaceRaised.withValues(alpha: 0.9),
                    compact: true,
                  ),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.38),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      mediaIcon(item.type),
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 3),
          Text(
            '${item.isVideo ? '动画' : '音频'} · ${item.episodeCount} 集',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}
