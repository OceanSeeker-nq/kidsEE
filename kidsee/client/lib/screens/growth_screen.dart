import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_app.dart';
import '../local/local_time.dart';
import '../models.dart';
import '../motion.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'content_detail_screen.dart';

class GrowthScreen extends StatefulWidget {
  const GrowthScreen({super.key});

  @override
  State<GrowthScreen> createState() => _GrowthScreenState();
}

class _GrowthScreenState extends State<GrowthScreen> {
  Map<String, dynamic>? _stats;
  List<Level> _levels = [];
  List<HistoryItem> _history = [];
  bool _loading = true;
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _stats == null;
      _error = null;
    });
    try {
      final local = await LocalApp.instance();
      final results = await Future.wait<dynamic>([
        // 单机：成长页的 /stats 聚合本地拼（级别 / 星标 / 词库 / 徽章 / 近七天）。
        _localStats(local, profile),
        state.loadLevels(),
        local.history(profile.id),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = Map<String, dynamic>.from(results[0] as Map);
        _levels = results[1] as List<Level>;
        _history = (results[2] as Map<String, dynamic>)['items'] is List
            ? ((results[2] as Map<String, dynamic>)['items'] as List)
                .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
                .toList()
            : [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  /// 单机版 `/api/profiles/:id/stats` 的等价物（成长页用）。
  ///
  /// 形状尽量贴齐后端，页面渲染逻辑一行不用改：
  ///   * `level` / `nextLevel` —— 当前阶段与下一阶段
  ///   * `stars`              —— `profiles.stars`
  ///   * `streak`             —— 本地没有 streak 表，暂给 0
  ///   * `progress`           —— 核心三遍进度（来自 content_progress）
  ///   * `totals`             —— 从历史里统计出来的时长
  ///   * `badges`             —— 本地徽章表（含是否已获得）
  ///   * `weekly`             —— 本地没有周报表，给 null（页面本来就有判空）
  Future<Map<String, dynamic>> _localStats(LocalApp local, Profile profile) async {
    final level = await local.level(profile.currentLevelId);
    final levels = await local.levels();
    final nextIndex = levels.indexWhere((l) => l.id == profile.currentLevelId) + 1;
    final next = (nextIndex > 0 && nextIndex < levels.length) ? levels[nextIndex] : null;

    Map<String, dynamic> levelJson(Level? l) => l == null
        ? <String, dynamic>{}
        : <String, dynamic>{
            'id': l.id,
            'externalCode': l.code,
            'name': l.name,
            'stage': l.stage,
            'ageMin': l.ageMin,
            'ageMax': l.ageMax,
            'targetVideoMin': l.targetVideoMin,
            'targetAudioMin': l.targetAudioMin,
            'wordTarget': l.wordTarget,
            'hoursTarget': l.hoursTarget,
            'description': l.description,
          };

    // 星标：直接读 profiles.stars（本地每次完成任务都实时累加）。
    final starRows = await local.db.query(
      'profiles',
      columns: <String>['stars'],
      where: 'id = ?',
      whereArgs: <Object?>[profile.id],
      limit: 1,
    );
    final stars = starRows.isEmpty ? 0 : toInt(starRows.first['stars']);

    // 徽章墙。
    final badgeRows = await local.growth.badges(profile.id);

    // 累计时长：本地没有汇总表，用 quota_usage 的近 7 天做一个近似总量，
    // 足够让「totals」卡片不空白；等移植 streak / 汇总后再换。
    final dates = lastNDates(todayString(), 7);
    final placeholders = List<String>.filled(dates.length, '?').join(', ');
    final usageRows = await local.db.rawQuery(
      '''
      SELECT COALESCE(SUM(CASE WHEN media_type = 'video' THEN used_sec ELSE 0 END), 0) AS video,
             COALESCE(SUM(CASE WHEN media_type = 'audio' THEN used_sec ELSE 0 END), 0) AS audio
      FROM quota_usage
      WHERE profile_id = ? AND usage_date IN ($placeholders)
      ''',
      <Object?>[profile.id, ...dates],
    );
    final videoSec = toInt(usageRows.first['video']);
    final audioSec = toInt(usageRows.first['audio']);

    // 连续完成天数（与家长首页同口径：从今天/昨天往前数 daily_plans 已完成）。
    final today = todayString();
    final streak = await _streakFor(local, profile.id, today);

    // 看过 / 听过内容次数：来自 content_progress × contents.media_type。
    final seenRows = await local.db.rawQuery(
      '''
      SELECT COALESCE(SUM(CASE WHEN c.media_type = 'video' THEN p.view_count ELSE 0 END), 0) AS seen,
             COALESCE(SUM(CASE WHEN c.media_type = 'audio' THEN p.view_count ELSE 0 END), 0) AS listen
      FROM content_progress p
      JOIN contents c ON c.id = p.content_id
      WHERE p.profile_id = ?
      ''',
      <Object?>[profile.id],
    );
    final seenCount = seenRows.isEmpty ? 0 : toInt(seenRows.first['seen']);
    final listenCount = seenRows.isEmpty ? 0 : toInt(seenRows.first['listen']);

    // 周报（页面已有判空，但真数据能撑起周进度图）。
    Map<String, Object?>? weekly;
    try {
      weekly = await local.report.weekly(profile.id);
    } catch (_) {
      weekly = null;
    }

    // 核心三遍进度（内容真实观看次数，来自 content_progress）。
    final progress = await local.challenges.levelProgressDetail(profile.id, levelJson(level)) ??
        <String, dynamic>{
          'level': levelJson(level),
          'coreCount': 0,
          'targetViews': 0,
          'views': 0,
          'percent': 0,
          'items': const <Object?>[],
        };

    return <String, dynamic>{
      'profileId': profile.id,
      'level': levelJson(level),
      'nextLevel': levelJson(next),
      'stars': stars,
      'streak': streak,
      'progress': progress,
      'totals': <String, dynamic>{
        'videoMin': (videoSec / 60 * 10).round() / 10,
        'audioMin': (audioSec / 60 * 10).round() / 10,
        'videoSec': videoSec,
        'audioSec': audioSec,
        'seenCount': seenCount,
        'listenCount': listenCount,
      },
      'badges': badgeRows.map((b) => Map<String, dynamic>.from(b)).toList(growable: false),
      'weekly': weekly,
    };
  }

  /// 连续完成天数：从今天（未完成则从昨天）往前逐日数 `daily_plans` 已完成。
  Future<int> _streakFor(LocalApp local, String profileId, String today) async {
    final rows = await local.db.query(
      'daily_plans',
      columns: const <String>['plan_date'],
      where: "profile_id = ? AND status = 'completed'",
      whereArgs: <Object?>[profileId],
    );
    if (rows.isEmpty) return 0;
    final done = <String>{for (final r in rows) r['plan_date'] as String};
    var cursor = today;
    if (!done.contains(cursor)) cursor = addDays(cursor, -1);
    var streak = 0;
    for (var i = 0; i < 400; i++) {
      if (!done.contains(cursor)) break;
      streak++;
      cursor = addDays(cursor, -1);
    }
    return streak;
  }

  Future<void> _openLevel(Level level) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      fallbackTitle: level.name,
      builder: (_) => _LevelSheet(
        level: level,
        profileId: profile.id,
        currentLevelId: profile.currentLevelId,
      ),
    );
  }

  Future<void> _openHistory(HistoryItem item) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentDetailScreen(
          contentId: item.contentId,
          profileId: profile.id,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    if (_loading) return const PageFrame(child: Center(child: LoadingView(message: '正在整理成长足迹…')));
    if (_error != null || _stats == null) {
      return PageFrame(child: Center(child: ErrorView(message: _error ?? '没有拿到成长数据', onRetry: _load)));
    }
    final stats = _stats!;
    final profile = state.activeProfile;
    final level = stats['level'] is Map ? Level.fromJson(Map<String, dynamic>.from(stats['level'] as Map)) : null;
    final progress = stats['progress'] is Map ? LevelProgress.fromJson(Map<String, dynamic>.from(stats['progress'] as Map)) : null;
    final nextLevel = stats['nextLevel'] is Map ? Level.fromJson(Map<String, dynamic>.from(stats['nextLevel'] as Map)) : null;
    final totals = Map<String, dynamic>.from(stats['totals'] as Map? ?? {});
    final badges = (stats['badges'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final weekly = stats['weekly'] is Map ? WeeklyReport.fromJson(Map<String, dynamic>.from(stats['weekly'] as Map)) : null;
    final r = Responsive.of(context);
    // 左栏是级别旅程列表（逐级展开、行高较大），右栏叠了 5 张统计卡。
    // 840–1199 时两栏各分到 ~400dp，旅程列表里的级别名会被压得折行，
    // 所以这个页面比别的要求更宽：到 large（1200dp）才开双栏。
    final wide = r.atLeast(WindowSize.large);

    return PageFrame(
      padded: false,
      child: RefreshIndicator(
        onRefresh: _load,
        color: context.palette.success,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(wide ? 32 : 18, 26, wide ? 32 : 18, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${profile?.name ?? '孩子'}的成长足迹', style: theme.textTheme.displaySmall),
                        const SizedBox(height: 5),
                        Text(
                          '慢慢来，每一次认真看和听，都会留下痕迹。',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 13, child: _LevelJourney(levels: _levels, currentLevelId: profile?.currentLevelId ?? 1, onOpen: _openLevel)),
                    const SizedBox(width: 20),
                    Expanded(flex: 10, child: Column(children: [
                      _GrowthSummary(
                        level: level,
                        progress: progress,
                        nextLevel: nextLevel,
                        stars: asInt(stats['stars']),
                        streak: asInt(stats['streak']),
                      ),
                      const SizedBox(height: 16),
                      _TotalsCard(totals: totals),
                      if (progress != null && progress.items.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        _CoreThreeCard(progress: progress),
                      ],
                      const SizedBox(height: 16),
                      _BadgesCard(badges: badges),
                      const SizedBox(height: 16),
                      if (weekly != null) _WeekMiniCard(weekly: weekly),
                    ])),
                  ],
                )
              else ...[
                _GrowthSummary(
                  level: level,
                  progress: progress,
                  nextLevel: nextLevel,
                  stars: asInt(stats['stars']),
                  streak: asInt(stats['streak']),
                ),
                const SizedBox(height: 16),
                _LevelJourney(levels: _levels, currentLevelId: profile?.currentLevelId ?? 1, onOpen: _openLevel),
                const SizedBox(height: 16),
                _TotalsCard(totals: totals),
                if (progress != null && progress.items.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _CoreThreeCard(progress: progress),
                ],
                const SizedBox(height: 16),
                _BadgesCard(badges: badges),
                const SizedBox(height: 16),
                if (weekly != null) _WeekMiniCard(weekly: weekly),
              ],
              const SizedBox(height: 18),
              _HistoryCard(items: _history, onOpen: _openHistory),
            ],
          ),
        ),
      ),
    );
  }
}

/// 核心三遍追踪（阶段 E2）：每个核心内容看满 3 遍算完成。
///
/// 为什么要封顶 3 次：反复看同一个内容不产生新的语言输入，
/// 所以进度按 min(实际次数, 3) 算，避免一个内容把级别进度刷满。
class _CoreThreeCard extends StatelessWidget {
  const _CoreThreeCard({required this.progress});
  final LevelProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final doneCount = progress.items.where((i) => i.done).length;
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.repeat_rounded,
                size: 18,
                color: context.palette.success,
              ),
              const SizedBox(width: 8),
              Text('核心三遍', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '$doneCount/${progress.items.length} 完成',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '每个核心内容看满 3 遍，这一级就算学透了。',
            style: theme.textTheme.labelSmall,
          ),
          const SizedBox(height: 14),
          for (final item in progress.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CoreRow(item: item),
            ),
        ],
      ),
    );
  }
}

class _CoreRow extends StatelessWidget {
  const _CoreRow({required this.item});
  final CoreProgressItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 8),
            // 三个小圆点：实心 = 看过
            for (var i = 0; i < item.target; i++) ...[
              Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.only(left: 3),
                decoration: BoxDecoration(
                  color: i < item.cappedCount
                      ? context.palette.success
                      : context.palette.borderDefault,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            const SizedBox(width: 8),
            Text(
              item.done ? '完成' : '${item.cappedCount}/${item.target}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: item.done
                    ? context.palette.brandPrimary
                    : context.palette.textSecondary,
                fontWeight: item.done ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GrowthSummary extends StatelessWidget {
  const _GrowthSummary({
    required this.level,
    required this.progress,
    required this.nextLevel,
    required this.stars,
    required this.streak,
  });

  final Level? level;
  final LevelProgress? progress;
  final Level? nextLevel;
  final int stars;
  final int streak;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = progress?.percent ?? 0;
    final color = stageColor(level?.stage);
    return SoftCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('当前级别', style: theme.textTheme.labelMedium),
              const Spacer(),
              Pill(label: level?.stage ?? '成长中', color: color, compact: true),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            level == null ? '—' : '${level!.code} · ${level!.name}',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              ProgressRing(
                value: percent / 100,
                size: 106,
                stroke: 10,
                color: color,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('$percent%', style: theme.textTheme.headlineSmall),
                    Text('本级别', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _MiniStat(value: '$stars', label: '星星'),
                        const SizedBox(width: 16),
                        _MiniStat(value: '$streak', label: '连续天数'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '核心内容重复输入 ${progress?.views ?? 0}/${progress?.targetViews ?? 0} 次。',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (nextLevel != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '下一站：${nextLevel!.code} · ${nextLevel!.name}',
                        style: theme.textTheme.labelSmall?.copyWith(color: color),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (level != null)
            Text(
              level!.description,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.65),
            ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class _LevelJourney extends StatelessWidget {
  const _LevelJourney({required this.levels, required this.currentLevelId, required this.onOpen});
  final List<Level> levels;
  final int currentLevelId;
  final ValueChanged<Level> onOpen;

  @override
  Widget build(BuildContext context) {
    final stages = <String, List<Level>>{};
    for (final level in levels) {
      stages.putIfAbsent(level.stage, () => []).add(level);
    }
    final orderedStages = kStageNames.where(stages.containsKey).toList();
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '分级成长地图',
            subtitle: 'P1–P24 · 四个阶段 · 点一个级别看看适合的内容',
            icon: Icons.map_rounded,
          ),
          const SizedBox(height: 16),
          for (var s = 0; s < orderedStages.length; s++) ...[
            _StageBlock(
              stage: orderedStages[s],
              levels: stages[orderedStages[s]]!,
              currentLevelId: currentLevelId,
              onOpen: onOpen,
            ),
            if (s < orderedStages.length - 1) const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class _StageBlock extends StatelessWidget {
  const _StageBlock({
    required this.stage,
    required this.levels,
    required this.currentLevelId,
    required this.onOpen,
  });

  final String stage;
  final List<Level> levels;
  final int currentLevelId;
  final ValueChanged<Level> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    // 阶段色 = 内容语义色（CVD 验证过的分类色），深浅主题共用。
    final color = stageColor(stage);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.075),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(9)),
                child: Center(
                  child: Text(
                    '${kStageNames.indexOf(stage) + 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text('$stage阶段', style: theme.textTheme.titleSmall),
              const SizedBox(width: 8),
              Text(
                '${levels.first.code}–${levels.last.code}',
                style: theme.textTheme.labelSmall,
              ),
              const Spacer(),
              if (levels.any((l) => l.id == currentLevelId))
                Pill(
                  label: '正在这里',
                  color: color,
                  background: p.surfacePrimary.withValues(alpha: 0.8),
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: levels.map((level) {
              final current = level.id == currentLevelId;
              return TvFocus(
                borderRadius: 12,
                onTap: () => onOpen(level),
                child: Container(
                  width: 132,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: current
                        ? color
                        : p.surfacePrimary.withValues(alpha: 0.82),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: current ? color : color.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        level.code,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: current ? Colors.white : color,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          level.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: current ? Colors.white : p.textPrimary,
                          ),
                        ),
                      ),
                      if (level.contentCount > 0)
                        Text(
                          '${level.contentCount}',
                          style: TextStyle(
                            fontSize: 10,
                            color: current ? Colors.white70 : p.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});
  final Map<String, dynamic> totals;

  @override
  Widget build(BuildContext context) {
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('累计收获', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  value: minutesLabel(asDouble(totals['videoMin'])),
                  label: '动画时间',
                  icon: Icons.ondemand_video_rounded,
                  color: AppColors.dataGold,
                  compact: true,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  value: minutesLabel(asDouble(totals['audioMin'])),
                  label: '熏听时间',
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
                  value: '${asInt(totals['contentViews'])}',
                  label: '内容学习次数',
                  icon: Icons.auto_stories_rounded,
                  compact: true,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  value: '${asInt(totals['episodesFinished'])}',
                  label: '完成集数',
                  icon: Icons.task_alt_rounded,
                  color: context.palette.success,
                  compact: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BadgesCard extends StatelessWidget {
  const _BadgesCard({required this.badges});
  final List<Map<String, dynamic>> badges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final earned = badges.where((b) => asBool(b['earned'])).length;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('成长徽章', style: theme.textTheme.titleLarge),
              const Spacer(),
              Text('$earned/${badges.length}', style: theme.textTheme.labelMedium),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children: badges.map((badge) {
              final isEarned = asBool(badge['earned']);
              return Tooltip(
                message: badge['desc']?.toString() ?? '',
                child: Container(
                  width: 88,
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                  decoration: BoxDecoration(
                    color: isEarned
                        ? context.palette.accent.withValues(alpha: 0.17)
                        : context.palette.surfaceSecondary,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isEarned
                          ? context.palette.accent.withValues(alpha: 0.55)
                          : context.palette.borderDefault,
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        isEarned ? Icons.workspace_premium_rounded : Icons.lock_outline_rounded,
                        color: isEarned
                            ? context.palette.dataGold
                            : context.palette.textSecondary.withValues(alpha: 0.4),
                        size: 25,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        badge['name']?.toString() ?? '',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: isEarned
                              ? context.palette.textPrimary
                              : context.palette.textSecondary,
                          fontWeight: isEarned ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _WeekMiniCard extends StatelessWidget {
  const _WeekMiniCard({required this.weekly});
  final WeeklyReport weekly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxMinutes = weekly.days.fold<double>(1, (m, d) => [m, d.videoMin + d.audioMin].reduce((a, b) => a > b ? a : b));
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('最近 7 天', style: theme.textTheme.titleLarge),
              const Spacer(),
              Pill(
                label: '完成率 ${weekly.completionPct}%',
                color: context.palette.success,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 92,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: weekly.days.map((day) {
                final total = day.videoMin + day.audioMin;
                final factor = total <= 0 ? 0.0 : (total / maxMinutes).clamp(0.05, 1.0);
                final isToday = day.date == todayIso();
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          total <= 0 ? '' : total.round().toString(),
                          style: theme.textTheme.labelSmall?.copyWith(fontSize: 9),
                        ),
                        const SizedBox(height: 3),
                        AnimatedContainer(
                          // 周柱状图长高。减少动效时零时长，柱子直接到最终高度——
                          // 数据本身一点不少，只是没有长高的过程。
                          duration: context.motion.medium,
                          height: 10 + factor * 50,
                          decoration: BoxDecoration(
                            color: isToday
                                ? context.palette.brandPrimary
                                : context.palette.success.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          weekdayLabel(day.date).replaceAll('周', ''),
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 9.5,
                            color: isToday
                                ? context.palette.brandPrimary
                                : context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '本周动画 ${minutesLabel(weekly.videoMin)} · 音频 ${minutesLabel(weekly.audioMin)} · 连续 ${weekly.streak} 天',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.items, required this.onOpen});
  final List<HistoryItem> items;
  final ValueChanged<HistoryItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '最近听过看过',
            subtitle: items.isEmpty ? '还没有播放记录' : '点一下回到上次的地方',
            icon: Icons.history_rounded,
          ),
          const SizedBox(height: 12),
          if (items.isEmpty)
            const EmptyState(
              title: '还没有足迹',
              message: '从今天的计划开始，看一集动画或听一首儿歌吧。',
              icon: Icons.pets_rounded,
            )
          else
            ...items.take(8).map(
                  (item) => TvFocus(
                    borderRadius: 14,
                    onTap: () => onOpen(item),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: context.palette.surfaceSecondary.withValues(
                            alpha: context.palette.isDark ? 1 : 0.65,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 58,
                                height: 44,
                                child: NetworkCover(url: item.coverUrl, radius: 10, icon: mediaIcon(item.mediaType)),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.episodeTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${item.contentTitle} · ${item.levelCode} · ${item.mediaType == 'video' ? '动画' : '音频'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${minutesLabel(item.positionSec / 60)} / ${minutesLabel(item.durationSec / 60)}',
                              style: theme.textTheme.labelSmall,
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              Icons.play_circle_fill_rounded,
                              color: context.palette.brandPrimary,
                              size: 25,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class _LevelSheet extends StatefulWidget {
  const _LevelSheet({required this.level, required this.profileId, required this.currentLevelId});
  final Level level;
  final String profileId;
  final int currentLevelId;

  @override
  State<_LevelSheet> createState() => _LevelSheetState();
}

class _LevelSheetState extends State<_LevelSheet> {
  List<ContentItem> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // 单机：按阶段拉本地内容。
      final local = await LocalApp.instance();
      final data = await local.contentList(
        profileId: widget.profileId,
        levelId: widget.level.id,
        limit: 24,
      );
      if (!mounted) return;
      setState(() {
        _items = (data['items'] as List? ?? [])
            .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = stageColor(widget.level.stage);
    // 背景与圆角由 showAppSheet 统一负责（手机是底部弹层、
    // TV/宽屏降级为 Dialog，两者容器外观不同）。
    // 这里**不能**再自绘一层 surfaceRaised + 圆角，
    // 否则降级成 Dialog 时会变成「白底方容器套一张圆角卡片」的双层。
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 拖拽把手只在底部弹层里有意义；Dialog 里没有拖拽手势。
            if (!Responsive.of(context).atLeast(WindowSize.expanded)) ...[
              Center(
                child: Container(
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: context.palette.borderStrong,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                  child: Center(
                    child: Text(
                      widget.level.code,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${widget.level.code} · ${widget.level.name}', style: theme.textTheme.headlineSmall),
                      Text(
                        '${widget.level.stage}阶段 · ${widget.level.ageRange} · ${widget.level.contentCount} 个内容',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                if (widget.level.id == widget.currentLevelId)
                  Pill(label: '当前级别', color: context.palette.success),
              ],
            ),
            const SizedBox(height: 12),
            Text(widget.level.description, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                Pill(
                  label: '动画参考 ${widget.level.targetVideoMin} 分钟/天',
                  color: context.palette.dataGold,
                  compact: true,
                ),
                Pill(
                  label: '音频参考 ${widget.level.targetAudioMin} 分钟/天',
                  color: context.palette.categoryPurple,
                  compact: true,
                ),
                Pill(
                  label: '词量 ${widget.level.wordTarget}',
                  color: context.palette.brandPrimary,
                  compact: true,
                ),
                Pill(
                  label: '累计 ${widget.level.hoursTarget} 小时',
                  color: context.palette.isDark
                      ? context.palette.textSecondary
                      : AppColors.inkMoss,
                  compact: true,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('这个级别的内容', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_error != null)
              ErrorView(message: _error!, onRetry: _load)
            else if (_items.isEmpty)
              const EmptyState(
                title: '这个级别还没有内容',
                message: '家长可以在家长中心上传，或者先把孩子的级别调到这里。',
                icon: Icons.video_library_outlined,
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = _items[index];
                    return TvFocus(
                      borderRadius: 14,
                      onTap: () {
                        final navigator = Navigator.of(context);
                        navigator.pop();
                        navigator.push(
                          MaterialPageRoute(
                            builder: (_) => ContentDetailScreen(
                              contentId: item.id,
                              profileId: widget.profileId,
                              initial: item,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: context.palette.surfaceSecondary,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 66,
                                height: 48,
                                child: NetworkCover(url: item.coverUrl, radius: 10, icon: mediaIcon(item.type)),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${item.isVideo ? '动画' : '音频'} · ${item.episodeCount} 集 · ${item.isCore ? '核心' : '拓展'}',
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
                    );
                  },
                ),
              ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
