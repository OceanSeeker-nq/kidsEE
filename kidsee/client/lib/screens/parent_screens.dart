import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../errors.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../motion.dart';
import '../parent_gate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'parent_settings_screens.dart';
import 'parent_tabs_screens.dart';

/* -------------------------------------------------------------------------- */
/* Parent shell                                                               */
/* -------------------------------------------------------------------------- */

class ParentShell extends StatefulWidget {
  const ParentShell({super.key});

  @override
  State<ParentShell> createState() => _ParentShellState();
}

class _ParentShellState extends State<ParentShell> {
  String? _reportsProfileId;

  static const _items = [
    (Icons.wb_sunny_outlined, Icons.wb_sunny_rounded, '启蒙'),
    (Icons.explore_outlined, Icons.explore_rounded, '拓展'),
    (Icons.menu_book_outlined, Icons.menu_book_rounded, '攻略'),
    (Icons.face_outlined, Icons.face_rounded, '我的'),
  ];

  void _exit() {
    final state = AppScope.read(context);
    state.lockParent();
    Navigator.of(context).pop();
  }

  void _openReports(String profileId) {
    setState(() => _reportsProfileId = profileId);
    AppScope.read(context).setParentTab(0);
    setState(() => _showReports = true);
  }

  /// 打开「家庭设置」页。
  ///
  /// 历史上这里写的是 `setParentTab(3)` —— 但第 3 个 Tab 是「我的」页面，
  /// `ParentSettingsScreen` 根本不在任何 Tab 里，也没被实例化过。
  /// 结果是点「家长设置 / 限制设置 / 管理」永远只是切到「我的」Tab，
  /// 看起来就是「点了没反应」（本来就在「我的」Tab 时甚至毫无变化）。
  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ParentSettingsScreen()),
    );
  }

  bool _showReports = false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.parentVerified) {
      return Scaffold(
        body: PageFrame(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SoftCard(
                padding: const EdgeInsets.all(30),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_clock_rounded,
                      size: 48,
                      color: context.palette.brandPrimary,
                    ),
                    const SizedBox(height: 16),
                    // 单机版没有「过期」这个概念（没有 token）。
                    // 这里只会因为「直接路由到家长页、没经过乘法验证」而出现，
                    // 文案改成「需要验证」更贴实际。
                    Text(
                      '需要家长验证',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '请完成下面的乘法题，和家长一起管理今天的屏幕时间。',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    AsyncActionButton(
                      label: '开始验证',
                      icon: Icons.lock_open_rounded,
                      expand: true,
                      onPressed: () async {
                        await ensureParentAccess(context, force: true);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('返回孩子模式'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    // 侧边栏 + 内容的双栏。阈值用 useSideNav（840dp）而不是原来的 980：
    // 宽屏时左侧是 _ParentRail，右侧才是页面，两者本来就是同一套
    // 「横向空间够不够放侧栏」的判断，用同一个语义以保持一致。
    final wide = Responsive.of(context).useSideNav;
    final tab = state.parentTab.clamp(0, _items.length - 1);
    final rawPages = <Widget>[
      _showReports
          ? ParentReportsScreen(initialProfileId: _reportsProfileId, embedded: true)
          : ParentOverviewScreen(
              onOpenReports: _openReports,
              onOpenSettings: _openSettings,
              onOpenContent: () => state.setParentTab(1),
            ),
      const ParentGrowScreen(embedded: true),
      const ParentGuideScreen(embedded: true),
      ParentMineScreen(
        onOpenSettings: _openSettings,
        onOpenContent: () => state.setParentTab(1),
      ),
    ];
    // 只为当前 Tab 构建内容：
    // 之前用 IndexedStack 会同时构建 4 个页面，其中 ParentPlanScreen
    // 等带 TextEditingController，切 Tab 时会触发
    // “A TextEditingController was used after being disposed”。
    Widget tabStack() {
      return KeyedSubtree(
        key: ValueKey('parent-tab-$tab'),
        child: rawPages[tab],
      );
    }

    return Scaffold(
      body: wide
          ? Row(
              children: [
                _ParentRail(
                  selected: tab,
                  onSelect: state.setParentTab,
                  familyName: asString(state.family?['name'], '我的家庭'),
                  onExit: _exit,
                ),
                Expanded(
                  child: tabStack(),
                ),
              ],
            )
          : tabStack(),
      bottomNavigationBar: wide
          ? null
          : _ParentBottomNav(
              selected: tab,
              onSelect: state.setParentTab,
              onExit: _exit,
            ),
    );
  }
}
class _ParentRail extends StatelessWidget {
  const _ParentRail({
    required this.selected,
    required this.onSelect,
    required this.familyName,
    required this.onExit,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final String familyName;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 232,
      decoration: BoxDecoration(
        color: context.palette.surfacePrimary,
        border: Border(right: BorderSide(color: context.palette.borderDefault)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: BrandMark(size: 40),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: context.palette.brandSubtle,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.family_restroom_rounded,
                      color: context.palette.brandPrimary,
                      size: 23,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('家长中心', style: theme.textTheme.titleSmall),
                          Text(
                            familyName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: ListView(
                  children: [
                    for (var i = 0; i < _ParentShellState._items.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: _ParentRailItem(
                          icon: _ParentShellState._items[i].$1,
                          selectedIcon: _ParentShellState._items[i].$2,
                          label: _ParentShellState._items[i].$3,
                          selected: selected == i,
                          onTap: () => onSelect(i),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 20),
              TextButton.icon(
                onPressed: onExit,
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('退出家长中心'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ParentRailItem extends StatelessWidget {
  const _ParentRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 16,
      onTap: onTap,
      // 与孩子端导航保持一致：label 说明去哪，selected 说明当前在哪。
      semanticLabel: label,
      semanticSelected: selected,
      child: AnimatedContainer(
        // 侧边导航选中态切换。减少动效时零时长（底色/字重仍然区分选中）。
        duration: context.motion.short,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? context.palette.brandSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                selected ? selectedIcon : icon,
                size: 22,
                color: selected ? context.palette.brandPrimary : context.palette.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? context.palette.brandPrimary : context.palette.textSecondary,
              ),
            ),
            const Spacer(),
            if (selected)
              SizedBox(
                width: 6,
                height: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.palette.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ParentBottomNav extends StatelessWidget {
  const _ParentBottomNav({
    required this.selected,
    required this.onSelect,
    required this.onExit,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.palette.surfacePrimary,
        border: Border(top: BorderSide(color: context.palette.borderDefault)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 68,
          child: Row(
            children: [
              for (var i = 0; i < _ParentShellState._items.length; i++)
                Expanded(
                  child: TvFocus(
                    borderRadius: 12,
                    onTap: () => onSelect(i),
                    semanticLabel: _ParentShellState._items[i].$3,
                    semanticSelected: selected == i,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            selected == i
                                ? _ParentShellState._items[i].$2
                                : _ParentShellState._items[i].$1,
                            size: 22,
                            color: selected == i
                                ? context.palette.brandPrimary
                                : context.palette.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _ParentShellState._items[i].$3,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: selected == i
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: selected == i
                                ? context.palette.brandPrimary
                                : context.palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              SizedBox(
                width: 54,
                child: TvFocus(
                  borderRadius: 12,
                  onTap: onExit,
                  semanticLabel: '退出家长中心',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: ExcludeSemantics(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.close_rounded,
                            size: 21,
                            color: context.palette.textSecondary,
                          ),
                          SizedBox(height: 3),
                          Text(
                            '退出',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Overview                                                                   */
/* -------------------------------------------------------------------------- */

class ParentOverviewScreen extends StatefulWidget {
  const ParentOverviewScreen({
    super.key,
    required this.onOpenReports,
    required this.onOpenSettings,
    required this.onOpenContent,
  });

  final void Function(String profileId) onOpenReports;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenContent;

  @override
  State<ParentOverviewScreen> createState() => _ParentOverviewScreenState();
}

class _ParentOverviewScreenState extends State<ParentOverviewScreen> {
  Map<String, dynamic>? _data;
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
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      // 单机：本地家庭概览外壳（孩子列表 + 人口计数）。
      final data = await (await localApp(context)).settings.familyOverviewShell();
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  /// 直接从「没有孩子档案」空态一键添加孩子（不再要求去设置里找）。
  Future<void> _addChild() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const ChildProfileEditorScreen(),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      await AppScope.read(context).refreshProfiles();
      if (!mounted) return;
      await _load();
    }
  }

  Future<void> _completeTask(String taskId, String title) async {
    final ok = await showConfirmDialog(
      context,
      title: '标记任务完成？',
      message: '把「$title」记为今天已完成。孩子端会立即看到进度变化。',
      confirmLabel: '标记完成',
    );
    if (!ok || !mounted) return;
    try {
      // 单机：直接标本地 daily_tasks。
      await (await localApp(context)).plans.completeTask(taskId, by: 'parent');
      if (!mounted) return;
      // 家长手动标记完成也可能解锁徽章；本地在这里不单独取，统一走下次刷新。
      showAppSnack(context, '已标记完成');
      await _load();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _bonus(String profileId, String mediaType) async {
    try {
      // 单机没有 bonus_quota 表，unlockSession 用「把今天已用时长减回去」
      // 达成同样的效果（见 LocalApp.unlockSession）。
      await (await localApp(context)).unlockSession(
        profileId: profileId,
        mediaType: mediaType,
        minutes: 10,
      );
      if (!mounted) return;
      showAppSnack(context, '已增加 10 分钟${mediaType == 'video' ? '视频' : '音频'}时间');
      await _load();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _retryParent() async {
    final ok = await recoverParentAccess(
      context,
      ApiException(403, 'PARENT_PIN_REQUIRED', ''),
    );
    if (ok && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final items = (_data?['items'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final alerts = (_data?['alerts'] as List? ?? []).map((e) => '$e').toList();
    final recent = (_data?['recentSessions'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final contentStats = _data?['contentStats'] is Map
        ? Map<String, dynamic>.from(_data!['contentStats'] as Map)
        : <String, dynamic>{};
    final storage = _data?['storage'] is Map
        ? Map<String, dynamic>.from(_data!['storage'] as Map)
        : <String, dynamic>{};
    final state = AppScope.of(context);

    var todayVideo = 0.0;
    var todayAudio = 0.0;
    var done = 0;
    var required = 0;
    var topStreak = 0;
    for (final item in items) {
      final quota = item['quota'] is Map
          ? Map<String, dynamic>.from(item['quota'] as Map)
          : {};
      todayVideo += asDouble((quota['video'] as Map?)?['usedMin']);
      todayAudio += asDouble((quota['audio'] as Map?)?['usedMin']);
      final plan = item['plan'] is Map
          ? Map<String, dynamic>.from(item['plan'] as Map)
          : {};
      done += asInt(plan['requiredDone']);
      required += asInt(plan['requiredCount']);
      final week = item['week'] is Map
          ? Map<String, dynamic>.from(item['week'] as Map)
          : {};
      topStreak = math.max(topStreak, asInt(week['streak']));
    }
    final completion = required == 0 ? 0 : ((done / required) * 100).round();

    return PageFrame(
      padded: false,
      child: RefreshIndicator(
        onRefresh: _load,
        color: context.palette.success,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            r.pagePadding,
            24,
            r.pagePadding,
            36,
          ),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('今天，家里怎么样？', style: theme.textTheme.displaySmall),
                      const SizedBox(height: 5),
                      Text(
                        '${dateLabel(todayIso())} · ${asString(state.family?['name'], '我的家庭')}',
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
            const SizedBox(height: 18),
            if (_loading)
              const SoftCard(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 60),
                  child: LoadingView(message: '正在汇总今天的家庭数据…'),
                ),
              )
            else if (_error != null)
              SoftCard(
                child: ErrorView(
                  message: _error!,
                  onRetry: _error!.contains('家长') ? _retryParent : _load,
                ),
              )
            else ...[
              if (alerts.isNotEmpty) ...[
                _AlertCard(alerts: alerts),
                const SizedBox(height: 16),
              ],
              StatGrid(
                children: [
                  StatTile(
                    value: '${todayVideo.round()} 分',
                    label: '今日视频',
                    icon: Icons.smart_display_rounded,
                    color: AppColors.chartVideo,
                  ),
                  StatTile(
                    value: '${todayAudio.round()} 分',
                    label: '今日音频',
                    icon: Icons.headphones_rounded,
                    color: AppColors.chartAudio,
                  ),
                  StatTile(
                    value: '$completion%',
                    label: '今日计划完成率',
                    icon: Icons.task_alt_rounded,
                    color: context.palette.brandPrimary,
                  ),
                  StatTile(
                    value: '${items.length}',
                    label: '孩子档案',
                    icon: Icons.child_care_rounded,
                    color: context.palette.error,
                  ),
                  StatTile(
                    value: '$topStreak 天',
                    label: '最长连续完成',
                    icon: Icons.local_fire_department_rounded,
                    color: AppColors.chartVideo,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SectionHeader(
                title: '每个孩子的今天',
                subtitle: '查看计划、额度和最近一次播放',
                icon: Icons.family_restroom_rounded,
                action: TextButton.icon(
                  onPressed: widget.onOpenSettings,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('限制设置'),
                ),
              ),
              const SizedBox(height: 12),
              if (items.isEmpty)
                SoftCard(
                  child: EmptyState(
                    title: '还没有孩子档案',
                    message: '添加第一个孩子后，系统会按级别生成每日计划。',
                    icon: Icons.child_care_rounded,
                    action: FilledButton.icon(
                      onPressed: _addChild,
                      icon: const Icon(Icons.add_rounded, size: 19),
                      label: const Text('添加孩子'),
                    ),
                  ),
                )
              else
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _ChildOverviewCard(
                      data: item,
                      onCompleteTask: _completeTask,
                      onBonus: _bonus,
                      onReports: widget.onOpenReports,
                      onSettings: widget.onOpenSettings,
                    ),
                  ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: SoftCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.video_library_rounded,
                                color: context.palette.brandPrimary,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  '内容库',
                                  style: theme.textTheme.titleLarge,
                                ),
                              ),
                              TextButton(
                                onPressed: widget.onOpenContent,
                                child: const Text('管理'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          StatGrid(
                            minTileWidth: 110,
                            children: [
                              StatTile(
                                value: '${asInt(contentStats['contents'])}',
                                label: '已上架内容',
                                compact: true,
                                icon: Icons.movie_rounded,
                              ),
                              StatTile(
                                value: '${asInt(contentStats['episodes'])}',
                                label: '节目',
                                compact: true,
                                icon: Icons.playlist_play_rounded,
                              ),
                              StatTile(
                                value:
                                    '${asInt(contentStats['emptyContents'])}',
                                label: '待上传节目',
                                compact: true,
                                icon: Icons.upload_file_rounded,
                                color: asInt(contentStats['emptyContents']) > 0
                                    ? context.palette.error
                                    : context.palette.brandPrimary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            asString(storage['note'], '媒体存储状态未知'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (r.useTwoPane) ...[
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 2,
                      child: SoftCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.dns_rounded,
                                  color: context.palette.brandPrimary,
                                ),
                                const SizedBox(width: 9),
                                Text(
                                  '存储与网络',
                                  style: theme.textTheme.titleLarge,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _InfoLine(
                              label: '模式',
                              value: asString(storage['storageMode'], 'local'),
                            ),
                            _InfoLine(
                              label: 'OSS',
                              value: asBool(storage['configured'])
                                  ? '已配置'
                                  : '未配置',
                            ),
                            if (storage['bucket'] != null)
                              _InfoLine(
                                label: 'Bucket',
                                value: asString(storage['bucket']),
                              ),
                            if (storage['region'] != null)
                              _InfoLine(
                                label: '地域',
                                value: asString(storage['region']),
                              ),
                            const SizedBox(height: 8),
                            Text(
                              '生产环境建议把视频放在 OSS，并用短期签名地址直连播放，3 Mbps 服务器只负责接口与记录。',
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 18),
              SoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.history_rounded,
                          color: context.palette.brandPrimary,
                        ),
                        const SizedBox(width: 9),
                        Text('最近播放', style: theme.textTheme.titleLarge),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (recent.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Text('还没有播放记录。'),
                      )
                    else
                      for (final row in recent)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            children: [
                              Text(
                                asString(row['avatar'], '🌱'),
                                style: const TextStyle(fontSize: 20),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${asString(row['profile_name'])} · ${asString(row['content_title'])}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Text(
                                      '${asString(row['episode_title'])} · ${asString(row['media_type']) == 'audio' ? '音频' : '视频'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                durationLabel(asInt(row['effective_sec'])),
                                style: theme.textTheme.labelSmall,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                _shortTime(asString(row['started_at'])),
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _shortTime(String iso) {
  if (iso.isEmpty) return '';
  final date = DateTime.tryParse(iso);
  if (date == null) return '';
  final local = date.toLocal();
  return '${pad2(local.month)}/${pad2(local.day)} ${pad2(local.hour)}:${pad2(local.minute)}';
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.alerts});
  final List<String> alerts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      // 提醒卡底色/描边走色板：写死浅黄会在深色主题下变成刺眼的白卡。
      color: context.palette.warningSurface,
      border: Border.all(color: context.palette.warningBorder),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.notifications_active_rounded,
                color: context.palette.dataGoldStrong,
                size: 21,
              ),
              const SizedBox(width: 8),
              Text(
                '需要留意',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: context.palette.dataGoldStrong,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final alert in alerts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: SizedBox(
                      width: 5,
                      height: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.chartVideo,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      alert,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.palette.dataGoldStrong,
                      ),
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

class _ChildOverviewCard extends StatelessWidget {
  const _ChildOverviewCard({
    required this.data,
    required this.onCompleteTask,
    required this.onBonus,
    required this.onReports,
    required this.onSettings,
  });

  final Map<String, dynamic> data;
  final Future<void> Function(String taskId, String title) onCompleteTask;
  final Future<void> Function(String profileId, String mediaType) onBonus;
  final void Function(String profileId) onReports;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = Profile.fromJson(
      Map<String, dynamic>.from(data['profile'] as Map? ?? {}),
    );
    final quotaRaw = Map<String, dynamic>.from(data['quota'] as Map? ?? {});
    final quota = QuotaPair.fromJson(quotaRaw);
    final plan = Map<String, dynamic>.from(data['plan'] as Map? ?? {});
    final tasks = (plan['tasks'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final week = Map<String, dynamic>.from(data['week'] as Map? ?? {});
    final last = data['lastActivity'] is Map
        ? Map<String, dynamic>.from(data['lastActivity'] as Map)
        : null;
    final pct = asInt(plan['progressPct']);

    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 760;
          final header = Row(
            children: [
              CircleAvatar(
                radius: 27,
                backgroundColor: profile.color.withValues(alpha: 0.18),
                child: Text(
                  profile.avatar,
                  style: const TextStyle(fontSize: 27),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            profile.name,
                            style: theme.textTheme.headlineSmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Pill(label: profile.levelCode, compact: true),
                      ],
                    ),
                    Text(
                      '${profile.level?.name ?? ''} · 连续 ${asInt(week['streak'])} 天',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 58,
                height: 58,
                child: ProgressRing(
                  value: pct / 100,
                  size: 58,
                  stroke: 6,
                  child: Text(
                    '$pct%',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: context.palette.brandPrimary,
                    ),
                  ),
                ),
              ),
            ],
          );

          final quotas = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _QuotaLine(
                quota: quota.video,
                onBonus: () => onBonus(profile.id, 'video'),
              ),
              const SizedBox(height: 9),
              _QuotaLine(
                quota: quota.audio,
                onBonus: () => onBonus(profile.id, 'audio'),
              ),
            ],
          );

          final weekStats = StatGrid(
            minTileWidth: 90,
            children: [
              StatTile(
                value: '${asDouble(week['videoMin']).round()} 分',
                label: '本周视频',
                compact: true,
              ),
              StatTile(
                value: '${asDouble(week['audioMin']).round()} 分',
                label: '本周音频',
                compact: true,
              ),
              StatTile(
                value: '${asInt(week['completionPct'])}%',
                label: '本周完成率',
                compact: true,
                color: context.palette.brandPrimary,
              ),
            ],
          );

          final taskList = Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Text('今日任务', style: theme.textTheme.titleSmall),
                    const SizedBox(width: 8),
                    Text(
                      '${asInt(plan['requiredDone'])}/${asInt(plan['requiredCount'])} 必做',
                      style: theme.textTheme.labelSmall,
                    ),
                    const Spacer(),
                    if (last != null)
                      Flexible(
                        child: Text(
                          '最近：${asString(last['episodeTitle'])}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                  ],
                ),
              ),
              if (tasks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('今天还没有生成计划任务。'),
                  ),
                )
              else
                for (final task in tasks)
                  _OverviewTaskRow(
                    task: task,
                    onComplete: () => onCompleteTask(
                      asString(task['id']),
                      asString(task['title']),
                    ),
                  ),
            ],
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 14),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: quotas),
                    const SizedBox(width: 20),
                    Expanded(flex: 6, child: taskList),
                  ],
                )
              else ...[
                quotas,
                const SizedBox(height: 14),
                taskList,
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: weekStats),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => onReports(profile.id),
                    icon: const Icon(Icons.insights_rounded, size: 17),
                    label: const Text('报告'),
                  ),
                  const SizedBox(width: 7),
                  IconButton(
                    tooltip: '额度与时段设置',
                    onPressed: onSettings,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _QuotaLine extends StatelessWidget {
  const _QuotaLine({required this.quota, required this.onBonus});
  final Quota quota;
  final VoidCallback onBonus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remaining = quota.unlimited ? '不限时' : '剩余 ${quota.remainingMin} 分';
    final used = quota.unlimited
        ? '今日 ${quota.usedMin} 分'
        : '已用 ${quota.usedMin}/${quota.dailyMin} 分';
    return Row(
      children: [
        Icon(
          mediaIcon(quota.mediaType),
          size: 19,
          color: quota.mediaType == 'video'
              ? AppColors.chartVideo
              : AppColors.chartAudio,
        ),
        const SizedBox(width: 7),
        SizedBox(
          width: 58,
          child: Text(quota.label, style: theme.textTheme.labelMedium),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppProgressBar(
                value: quota.progress,
                height: 8,
                color: quota.mediaType == 'video'
                    ? AppColors.chartVideo
                    : AppColors.chartAudio,
              ),
              const SizedBox(height: 4),
              Text(
                '$used · $remaining',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '加 10 分钟',
          onPressed: onBonus,
          visualDensity: VisualDensity.compact,
          icon: Icon(
            Icons.add_circle_outline_rounded,
            size: 21,
            color: context.palette.brandPrimary,
          ),
        ),
      ],
    );
  }
}

class _OverviewTaskRow extends StatelessWidget {
  const _OverviewTaskRow({required this.task, required this.onComplete});
  final Map<String, dynamic> task;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = asString(task['status']) == 'completed';
    final mediaType = asString(task['mediaType'], 'video');
    final pct = asInt(task['progressPct']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: mediaColor(mediaType).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(mediaIcon(mediaType), size: 15, color: context.palette.textPrimary),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        asString(task['title']),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          decoration: done ? TextDecoration.lineThrough : null,
                          color: done ? context.palette.textSecondary : context.palette.textPrimary,
                        ),
                      ),
                    ),
                    if (asBool(task['required']) && !done)
                      Pill(label: '必做', color: context.palette.brandPrimary, compact: true),
                  ],
                ),
                if (!done && pct > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: AppProgressBar(
                      value: pct / 100,
                      height: 3,
                      color: mediaColor(mediaType),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (done)
            Icon(
              Icons.check_circle_rounded,
              color: context.palette.success,
              size: 20,
            )
          else
            TextButton(
              onPressed: onComplete,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('完成', style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            child: Text(label, style: Theme.of(context).textTheme.labelSmall),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: context.palette.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Reports                                                                   */
/* -------------------------------------------------------------------------- */

class ParentReportsScreen extends StatefulWidget {
  const ParentReportsScreen({
    super.key,
    this.initialProfileId,
    this.embedded = false,
  });

  final String? initialProfileId;
  final bool embedded;

  @override
  State<ParentReportsScreen> createState() => _ParentReportsScreenState();
}

class _ParentReportsScreenState extends State<ParentReportsScreen> {
  String _mode = 'daily';
  String _date = todayIso();
  String _weekEnd = todayIso();
  String _month = todayIso().substring(0, 7);
  String? _profileId;
  DailyReport? _daily;
  Map<String, dynamic> _dailyRaw = {};
  WeeklyReport? _weekly;
  Map<String, dynamic> _weeklyRaw = {};
  MonthlyReport? _monthly;
  List<Map<String, dynamic>> _sessions = [];
  bool _loading = true;
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final profiles = AppScope.read(context).profiles;
      _profileId =
          widget.initialProfileId ??
          (profiles.isNotEmpty ? profiles.first.id : null);
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant ParentReportsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialProfileId != null &&
        widget.initialProfileId != oldWidget.initialProfileId) {
      _profileId = widget.initialProfileId;
      _load();
    }
  }

  Future<void> _load() async {
    final report = (await localApp(context)).report;
    final profileId = _profileId;
    if (profileId == null) {
      setState(() {
        _loading = false;
        _error = '还没有孩子档案';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_mode == 'daily') {
        // 单机：日报里已经带了 `sessions`（按媒体类型聚合），不用第二次查询。
        final data = await report.daily(profileId, date: _date);
        if (!mounted) return;
        setState(() {
          _dailyRaw = Map<String, dynamic>.from(data);
          _daily = DailyReport.fromJson(Map<String, dynamic>.from(data));
          _sessions = (data['sessions'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _loading = false;
        });
      } else if (_mode == 'weekly') {
        final data = await report.weekly(profileId, endDate: _weekEnd);
        if (!mounted) return;
        setState(() {
          _weeklyRaw = Map<String, dynamic>.from(data);
          _weekly = WeeklyReport.fromJson(Map<String, dynamic>.from(data));
          _loading = false;
        });
      } else {
        final data = await report.monthly(profileId, month: _month);
        if (!mounted) return;
        setState(() {
          _monthly = MonthlyReport.fromJson(Map<String, dynamic>.from(data));
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  void _setMode(String mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    _load();
  }

  void _shiftDay(int delta) {
    final base = parseIsoDate(_date) ?? DateTime.now();
    final target = base.add(Duration(days: delta));
    final iso = '${target.year}-${pad2(target.month)}-${pad2(target.day)}';
    if (iso.compareTo(todayIso()) > 0) return;
    setState(() => _date = iso);
    _load();
  }

  void _shiftWeek(int delta) {
    final base = parseIsoDate(_weekEnd) ?? DateTime.now();
    final target = base.add(Duration(days: delta * 7));
    final iso = '${target.year}-${pad2(target.month)}-${pad2(target.day)}';
    if (iso.compareTo(todayIso()) > 0) return;
    setState(() => _weekEnd = iso);
    _load();
  }

  void _shiftMonth(int delta) {
    final parts = _month.split('-');
    if (parts.length != 2) return;
    final shifted = DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]) + delta,
      1,
    );
    final value = '${shifted.year}-${pad2(shifted.month)}';
    if (value.compareTo(todayIso().substring(0, 7)) > 0) return;
    setState(() => _month = value);
    _load();
  }

  String get _navLabel {
    switch (_mode) {
      case 'weekly':
        final end = _weekly;
        if (end == null) return '本周';
        return '${shortDate(end.startDate)} – ${shortDate(end.endDate)}';
      case 'monthly':
        final parts = _month.split('-');
        return parts.length == 2
            ? '${parts[0]} 年 ${int.parse(parts[1])} 月'
            : _month;
      default:
        return dateLabel(_date);
    }
  }

  bool get _canGoForward {
    switch (_mode) {
      case 'weekly':
        return _weekEnd.compareTo(todayIso()) < 0;
      case 'monthly':
        return _month.compareTo(todayIso().substring(0, 7)) < 0;
      default:
        return _date.compareTo(todayIso()) < 0;
    }
  }

  void _shift(int delta) {
    if (_mode == 'weekly') {
      _shiftWeek(delta);
    } else if (_mode == 'monthly') {
      _shiftMonth(delta);
    } else {
      _shiftDay(delta);
    }
  }

  Future<void> _retryParent() async {
    final ok = await recoverParentAccess(
      context,
      ApiException(403, 'PARENT_PIN_REQUIRED', ''),
    );
    if (ok && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = AppScope.of(context);
    final profile = state.profiles.where((p) => p.id == _profileId).toList();
    final active = profile.isEmpty ? null : profile.first;
    final r = Responsive.of(context);

    final content = RefreshIndicator(
      onRefresh: _load,
      color: context.palette.success,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          widget.embedded ? r.pagePadding : 18,
          widget.embedded ? 24 : 12,
          widget.embedded ? r.pagePadding : 18,
          36,
        ),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.embedded) ...[
                IconButton(
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('成长报告', style: theme.textTheme.displaySmall),
                    const SizedBox(height: 4),
                    Text(
                      active == null
                          ? '按天、按周、按月查看真实的有效播放时间。'
                          : '${active.name} · 有效播放时间与计划完成情况',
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
          const SizedBox(height: 16),
          SoftCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<String>(
                    initialValue: _profileId,
                    decoration: const InputDecoration(
                      labelText: '孩子',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    items: [
                      for (final p in state.profiles)
                        DropdownMenuItem(
                          value: p.id,
                          child: Text(
                            '${p.avatar}  ${p.name} · ${p.levelCode}',
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _profileId = value);
                      _load();
                    },
                  ),
                ),
                SegmentedButton<String>(
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: context.palette.brandSubtle,
                    selectedForegroundColor: context.palette.brandPrimary,
                    foregroundColor: context.palette.textSecondary,
                  ),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'daily', label: Text('按天')),
                    ButtonSegment(value: 'weekly', label: Text('按周')),
                    ButtonSegment(value: 'monthly', label: Text('按月')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (values) => _setMode(values.first),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '上一段',
                      onPressed: () => _shift(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 138,
                        maxWidth: 210,
                      ),
                      child: Text(
                        _navLabel,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '下一段',
                      onPressed: _canGoForward ? () => _shift(1) : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _date = todayIso();
                          _weekEnd = todayIso();
                          _month = todayIso().substring(0, 7);
                        });
                        _load();
                      },
                      child: const Text('回到今天'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const SoftCard(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 70),
                child: LoadingView(message: '正在计算有效播放时间…'),
              ),
            )
          else if (_error != null)
            SoftCard(
              child: ErrorView(
                message: _error!,
                onRetry: _error!.contains('家长') ? _retryParent : _load,
              ),
            )
          else if (_mode == 'daily' && _daily != null)
            _DailyReportView(
              report: _daily!,
              raw: _dailyRaw,
              sessions: _sessions,
              profile: active,
            )
          else if (_mode == 'weekly' && _weekly != null)
            _WeeklyReportView(report: _weekly!, raw: _weeklyRaw)
          else if (_mode == 'monthly' && _monthly != null)
            _MonthlyReportView(report: _monthly!),
        ],
      ),
    );

    if (widget.embedded) {
      return PageFrame(padded: false, child: content);
    }
    return Scaffold(body: PageFrame(child: content));
  }
}

class _KpiWrap extends StatelessWidget {
  const _KpiWrap({required this.items});
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    // 用等宽网格，否则裸 Wrap 左对齐、窄屏右侧留大片空白。
    return StatGrid(children: items);
  }
}

class _DailyReportView extends StatelessWidget {
  const _DailyReportView({
    required this.report,
    required this.raw,
    required this.sessions,
    required this.profile,
  });

  final DailyReport report;
  final Map<String, dynamic> raw;
  final List<Map<String, dynamic>> sessions;
  final Profile? profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quota = raw['quota'] is Map
        ? QuotaPair.fromJson(Map<String, dynamic>.from(raw['quota'] as Map))
        : null;
    final plan = report.plan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _KpiWrap(
          items: [
            StatTile(
              value: minutesLabel(report.videoMin),
              label: '视频',
              icon: Icons.smart_display_rounded,
              color: AppColors.chartVideo,
            ),
            StatTile(
              value: minutesLabel(report.audioMin),
              label: '音频',
              icon: Icons.headphones_rounded,
              color: AppColors.chartAudio,
            ),
            StatTile(
              value: '${report.completionPct}%',
              label: '必做完成率',
              icon: Icons.task_alt_rounded,
              color: context.palette.brandPrimary,
            ),
            StatTile(
              value: plan == null
                  ? '—'
                  : '${report.requiredDone}/${report.requiredCount}',
              label: '完成任务',
              icon: Icons.checklist_rounded,
              color: context.palette.error,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (quota != null)
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: '当天额度',
                  subtitle: '按有效播放时间计算，拖进度不算',
                  icon: Icons.speed_rounded,
                ),
                const SizedBox(height: 12),
                _LargeQuotaLine(quota: quota.video),
                const SizedBox(height: 12),
                _LargeQuotaLine(quota: quota.audio),
              ],
            ),
          ),
        const SizedBox(height: 14),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: '计划明细',
                subtitle: plan == null
                    ? '这一天没有生成计划'
                    : '${plan.tasks.length} 个任务 · 完成 ${plan.requiredDone}/${plan.requiredCount}',
                icon: Icons.event_note_rounded,
              ),
              const SizedBox(height: 10),
              if (plan == null || plan.tasks.isEmpty)
                const Text('这一天没有计划任务。')
              else
                for (final task in plan.tasks)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          mediaIcon(task.mediaType),
                          size: 20,
                          color: context.palette.textSecondary,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                task.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                '${roleLabel(task.role)} · 目标 ${durationLabel(task.targetSec)} · ${task.done ? '已完成' : '进度 ${task.progressPct}%'}',
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                        if (task.required) Pill(label: '必做', compact: true),
                        const SizedBox(width: 7),
                        Icon(
                          task.done
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color: task.done ? context.palette.success : context.palette.borderDefault,
                          size: 21,
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (report.categories.isNotEmpty)
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: '内容类别',
                  subtitle: '按类别合并当天的有效播放时间',
                  icon: Icons.category_rounded,
                ),
                const SizedBox(height: 12),
                _CategoryBars(categories: report.categories),
              ],
            ),
          ),
        if (report.categories.isNotEmpty) const SizedBox(height: 14),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: '播放记录',
                subtitle: sessions.isEmpty
                    ? '这一天还没有播放'
                    : '${sessions.length} 次播放会话',
                icon: Icons.history_rounded,
              ),
              const SizedBox(height: 8),
              if (sessions.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('没有会话记录。'),
                )
              else
                for (final session in sessions)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Text(
                          asString(session['avatar'], '🌱'),
                          style: const TextStyle(fontSize: 19),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                asString(session['episodeTitle']),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                '${asString(session['profileName'])} · ${asString(session['contentTitle'])} · ${statusLabel(asString(session['status']))}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          durationLabel(asInt(session['effectiveSec'])),
                          style: theme.textTheme.labelSmall,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _shortTime(asString(session['startedAt'])),
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LargeQuotaLine extends StatelessWidget {
  const _LargeQuotaLine({required this.quota});
  final Quota quota;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = quota.mediaType == 'video'
        ? AppColors.chartVideo
        : AppColors.chartAudio;
    final allowance = quota.unlimited ? 0 : quota.dailySec + quota.bonusSec;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(mediaIcon(quota.mediaType), color: color, size: 20),
            const SizedBox(width: 7),
            Text(quota.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
            const Spacer(),
            Text(
              quota.unlimited
                  ? '${quota.usedMin} 分钟（不限时）'
                  : '${quota.usedMin} / ${(allowance / 60).toStringAsFixed(0)} 分钟',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium,
            ),
          ],
        ),
        const SizedBox(height: 7),
        AppProgressBar(value: quota.progress, height: 9, color: color),
        const SizedBox(height: 5),
        Text(
          [
            if (!quota.unlimited) '剩余 ${quota.remainingMin} 分钟',
            if (quota.bonusSec > 0) '含家长加时 ${(quota.bonusSec / 60).round()} 分钟',
            if (quota.quietStart != null)
              '休息 ${quota.quietStart}–${quota.quietEnd}',
            if (quota.requireTasksFirst) '需先完成必做',
          ].join(' · '),
          style: theme.textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _WeeklyReportView extends StatelessWidget {
  const _WeeklyReportView({required this.report, required this.raw});
  final WeeklyReport report;
  final Map<String, dynamic> raw;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = (raw['categories'] as List? ?? [])
        .map((e) => CategoryTime.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final suggestions = report.suggestions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _KpiWrap(
          items: [
            StatTile(
              value: minutesLabel(report.videoMin),
              label: '本周视频',
              icon: Icons.smart_display_rounded,
              color: AppColors.chartVideo,
            ),
            StatTile(
              value: minutesLabel(report.audioMin),
              label: '本周音频',
              icon: Icons.headphones_rounded,
              color: AppColors.chartAudio,
            ),
            StatTile(
              value: '${report.completionPct}%',
              label: '必做完成率',
              icon: Icons.task_alt_rounded,
              color: context.palette.brandPrimary,
            ),
            StatTile(
              value: '${report.streak} 天',
              label: '连续完成',
              icon: Icons.local_fire_department_rounded,
              color: AppColors.chartVideo,
            ),
          ],
        ),
        const SizedBox(height: 14),
        SoftCard(
          color: context.palette.brandSubtle,
          border: Border.all(color: context.palette.success.withValues(alpha: 0.35)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.flag_rounded,
                    color: context.palette.brandPrimary,
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '本周目标 ${report.goalMin} 分钟',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    report.goalPct > 999 ? '999%+' : '${report.goalPct}%',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: context.palette.brandPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              AppProgressBar(
                value: (report.goalPct / 100).clamp(0.0, 1.0).toDouble(),
                color: context.palette.brandPrimary,
                height: 9,
              ),
              const SizedBox(height: 6),
              Text(
                '已累计 ${minutesLabel(report.goalTotalMin)}（视频 + 音频）· 目标可在家庭设置里调整',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: '每天看了多久、听了多久',
                subtitle:
                    '${shortDate(report.startDate)} – ${shortDate(report.endDate)} · 有效播放分钟',
                icon: Icons.bar_chart_rounded,
              ),
              const SizedBox(height: 12),
              const _Legend(
                items: [
                  (AppColors.chartVideo, '视频'),
                  (AppColors.chartAudio, '音频'),
                ],
              ),
              const SizedBox(height: 14),
              _WeeklyBars(days: report.days),
              const SizedBox(height: 10),
              _ReportTableCard(
                title: '查看本周数据表',
                columns: const ['日期', '视频', '音频', '完成率'],
                rows: [
                  for (final day in report.days)
                    [
                      dateLabel(day.date, todayWord: false),
                      minutesLabel(day.videoMin),
                      minutesLabel(day.audioMin),
                      '${day.completionPct}%',
                    ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (categories.isNotEmpty)
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: '类别时间分布',
                  subtitle: '同一类别里再分视频与音频',
                  icon: Icons.category_rounded,
                ),
                const SizedBox(height: 10),
                const _Legend(
                  items: [
                    (AppColors.chartVideo, '视频'),
                    (AppColors.chartAudio, '音频'),
                  ],
                ),
                const SizedBox(height: 12),
                _CategoryBars(categories: categories),
              ],
            ),
          ),
        const SizedBox(height: 14),
        SoftCard(
          color: context.palette.brandSubtle,
          border: Border.all(color: context.palette.success.withValues(alpha: 0.35)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.tips_and_updates_rounded,
                    color: context.palette.brandPrimary,
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Text('本周建议', style: theme.textTheme.titleSmall),
                ],
              ),
              const SizedBox(height: 8),
              for (final tip in suggestions)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: SizedBox(
                          width: 5,
                          height: 5,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: context.palette.success,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tip,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.items});
  final List<(Color, String)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final item in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: item.$1,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                item.$2,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: context.palette.textPrimary),
              ),
            ],
          ),
      ],
    );
  }
}

class _WeeklyBars extends StatelessWidget {
  const _WeeklyBars({required this.days});
  final List<WeekDayReport> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var peak = 0.0;
    for (final day in days) {
      peak = math.max(peak, math.max(day.videoMin, day.audioMin));
    }
    final maxValue = _niceCeil(peak <= 0 ? 20 : peak);
    return LayoutBuilder(
      builder: (context, constraints) {
        final chartHeight = 210.0;
        final labelWidth = 38.0;
        final plotWidth = math.max(
          240.0,
          constraints.maxWidth - labelWidth - 8,
        );
        final groupWidth = plotWidth / math.max(1, days.length);
        return SizedBox(
          height: chartHeight + 30,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: labelWidth,
                height: chartHeight,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i <= 4; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          '${(maxValue * (4 - i) / 4).round()}',
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    SizedBox(
                      height: chartHeight,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                for (var i = 0; i <= 4; i++)
                                  Container(
                                    height: 1,
                                    color: context.palette.borderDefault.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Positioned.fill(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final day in days)
                                  Expanded(
                                    child: _DayBarGroup(
                                      day: day,
                                      maxValue: maxValue,
                                      groupWidth: groupWidth,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final day in days)
                          Expanded(
                            child: Text(
                              weekdayLabel(day.date),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              style: theme.textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DayBarGroup extends StatelessWidget {
  const _DayBarGroup({
    required this.day,
    required this.maxValue,
    required this.groupWidth,
  });

  final WeekDayReport day;
  final double maxValue;
  final double groupWidth;

  @override
  Widget build(BuildContext context) {
    final barWidth = (groupWidth * 0.20).clamp(7.0, 17.0);
    final plotHeight = 210.0;
    Widget bar(double value, Color color, String label) {
      final height = maxValue <= 0
          ? 0.0
          : (value / maxValue) * (plotHeight - 4);
      return Tooltip(
        message:
            '${dateLabel(day.date, todayWord: false)} · $label ${minutesLabel(value)}',
        child: Semantics(
          label:
              '${dateLabel(day.date, todayWord: false)} $label ${minutesLabel(value)}',
          child: Container(
            width: barWidth,
            height: height < 2 ? 2 : height,
            decoration: BoxDecoration(
              color: height < 2 ? AppColors.chartTrack : color,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(4),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              bar(day.videoMin, AppColors.chartVideo, '视频'),
              const SizedBox(width: 3),
              bar(day.audioMin, AppColors.chartAudio, '音频'),
            ],
          ),
        ],
      ),
    );
  }
}

double _niceCeil(double value) {
  if (value <= 0) return 5;
  if (value <= 5) return 5;
  if (value <= 10) return 10;
  if (value <= 20) return 20;
  if (value <= 30) return 30;
  if (value <= 45) return 45;
  if (value <= 60) return 60;
  return (value / 15).ceil() * 15.0;
}

class _CategoryBars extends StatelessWidget {
  const _CategoryBars({required this.categories});
  final List<CategoryTime> categories;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final grouped = <String, ({double video, double audio})>{};
    for (final item in categories) {
      final current = grouped[item.category] ?? (video: 0.0, audio: 0.0);
      grouped[item.category] = item.mediaType == 'audio'
          ? (video: current.video, audio: current.audio + item.min)
          : (video: current.video + item.min, audio: current.audio);
    }
    final entries = grouped.entries.toList()
      ..sort(
        (a, b) => (b.value.video + b.value.audio).compareTo(
          a.value.video + a.value.audio,
        ),
      );
    final maxTotal = entries.isEmpty
        ? 1.0
        : entries.map((e) => e.value.video + e.value.audio).reduce(math.max);
    return Column(
      children: [
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 86,
                  child: Text(
                    entry.key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 14,
                      child: Row(
                        children: [
                          if (entry.value.video > 0)
                            Expanded(
                              flex: math.max(
                                1,
                                (entry.value.video * 100).round(),
                              ),
                              child: Container(color: AppColors.chartVideo),
                            ),
                          if (entry.value.video > 0 && entry.value.audio > 0)
                            const SizedBox(width: 2),
                          if (entry.value.audio > 0)
                            Expanded(
                              flex: math.max(
                                1,
                                (entry.value.audio * 100).round(),
                              ),
                              child: Container(color: AppColors.chartAudio),
                            ),
                          if (entry.value.video + entry.value.audio < maxTotal)
                            Expanded(
                              flex: math.max(
                                1,
                                ((maxTotal -
                                            entry.value.video -
                                            entry.value.audio) *
                                        100)
                                    .round(),
                              ),
                              child: Container(color: AppColors.chartTrack),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 76,
                  child: Text(
                    minutesLabel(entry.value.video + entry.value.audio),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MonthlyReportView extends StatelessWidget {
  const _MonthlyReportView({required this.report});
  final MonthlyReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _KpiWrap(
          items: [
            StatTile(
              value: minutesLabel(report.videoMin),
              label: '本月视频',
              icon: Icons.smart_display_rounded,
              color: AppColors.chartVideo,
            ),
            StatTile(
              value: minutesLabel(report.audioMin),
              label: '本月音频',
              icon: Icons.headphones_rounded,
              color: AppColors.chartAudio,
            ),
            StatTile(
              value: '${report.completionPct}%',
              label: '必做完成率',
              icon: Icons.task_alt_rounded,
              color: context.palette.brandPrimary,
            ),
            StatTile(
              value: '${report.activeDays} 天',
              label: '有学习记录',
              icon: Icons.calendar_month_rounded,
              color: context.palette.error,
            ),
            StatTile(
              value: '${report.completedDays} 天',
              label: '完整完成',
              icon: Icons.emoji_events_rounded,
              color: AppColors.chartVideo,
            ),
          ],
        ),
        const SizedBox(height: 14),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: '每日使用热力',
                subtitle: '颜色越深，当天视频 + 音频的有效时间越长',
                icon: Icons.calendar_month_rounded,
              ),
              const SizedBox(height: 14),
              _MonthlyHeatmap(report: report),
              const SizedBox(height: 12),
              Text(
                '点任意日期查看当天明细。空格表示当天没有记录；浅色格表示有记录但时间较短。',
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 10),
              _ReportTableCard(
                title: '查看本月数据表',
                columns: const ['日期', '视频', '音频', '完成'],
                rows: [
                  for (final day in report.days)
                    [
                      dateLabel(day.date, todayWord: false),
                      minutesLabel(day.videoMin),
                      minutesLabel(day.audioMin),
                      day.requiredCount == 0
                          ? '无计划'
                          : '${day.requiredDone}/${day.requiredCount}',
                    ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MonthlyHeatmap extends StatelessWidget {
  const _MonthlyHeatmap({required this.report});
  final MonthlyReport report;

  int _stepFor(double min) {
    if (min <= 0) return -1;
    if (min < 10) return 0;
    if (min < 20) return 1;
    if (min < 30) return 2;
    if (min < 45) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byDate = {for (final day in report.days) day.date: day};
    final parts = report.month.split('-');
    if (parts.length != 2) return const SizedBox.shrink();
    final year = int.tryParse(parts[0]) ?? DateTime.now().year;
    final month = int.tryParse(parts[1]) ?? DateTime.now().month;
    final first = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading = first.weekday - 1;
    final totalCells = leading + daysInMonth;
    final rows = (totalCells / 7).ceil();
    final today = todayIso();

    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = constraints.maxWidth < 420 ? 4.0 : 6.0;
        final cellWidth = (constraints.maxWidth - gap * 6) / 7;
        final cellHeight = math.min(52.0, math.max(34.0, cellWidth * 0.72));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                for (final label in const ['一', '二', '三', '四', '五', '六', '日'])
                  Expanded(
                    child: Center(
                      child: Text(label, style: theme.textTheme.labelSmall),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            for (var row = 0; row < rows; row++)
              Padding(
                padding: EdgeInsets.only(bottom: gap),
                child: Row(
                  children: [
                    for (var col = 0; col < 7; col++)
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final index = row * 7 + col;
                            final dayNumber = index - leading + 1;
                            if (dayNumber < 1 || dayNumber > daysInMonth) {
                              return SizedBox(height: cellHeight);
                            }
                            final date = '${report.month}-${pad2(dayNumber)}';
                            final day = byDate[date];
                            final step = _stepFor(day?.totalMin ?? 0);
                            final fill = step < 0
                                ? AppColors.chartTrack
                                : AppColors.heatSteps[step];
                            final dark = step >= 2;
                            final future = date.compareTo(today) > 0;
                            return Padding(
                              padding: EdgeInsets.only(
                                right: col == 6 ? 0 : gap,
                              ),
                              child: Tooltip(
                                message: day == null
                                    ? '$date · 暂无数据'
                                    : '$date · 视频 ${minutesLabel(day.videoMin)} · 音频 ${minutesLabel(day.audioMin)}',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: day == null || future
                                      ? null
                                      : () => _showDay(context, date, day),
                                  child: Container(
                                    height: cellHeight,
                                    decoration: BoxDecoration(
                                      color: future ? context.palette.surfaceSecondary : fill,
                                      borderRadius: BorderRadius.circular(10),
                                      border: date == today
                                          ? Border.all(
                                              color: context.palette.brandPrimary,
                                              width: 1.8,
                                            )
                                          : null,
                                    ),
                                    padding: const EdgeInsets.fromLTRB(
                                      7,
                                      5,
                                      5,
                                      4,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '$dayNumber',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: dark
                                                    ? Colors.white
                                                    : context.palette.textSecondary,
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        if (day != null && day.totalMin > 0)
                                          Text(
                                            day.totalMin < 1
                                                ? '<1m'
                                                : '${day.totalMin.round()}m',
                                            maxLines: 1,
                                            overflow: TextOverflow.clip,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  fontSize: 9.5,
                                                  color: dark
                                                      ? context.palette.onBrandPrimary.withValues(
                                                          alpha: 0.9,
                                                        )
                                                      : context.palette.textSecondary,
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('少', style: theme.textTheme.labelSmall),
                const _HeatSwatch(color: AppColors.chartTrack, label: '无'),
                for (var i = 0; i < AppColors.heatSteps.length; i++)
                  _HeatSwatch(
                    color: AppColors.heatSteps[i],
                    label: switch (i) {
                      0 => '<10',
                      1 => '<20',
                      2 => '<30',
                      3 => '<45',
                      _ => '45+',
                    },
                  ),
                Text('分钟', style: theme.textTheme.labelSmall),
              ],
            ),
          ],
        );
      },
    );
  }

  void _showDay(BuildContext context, String date, MonthDayReport day) {
    showAppSheet<void>(
      context: context,
      fallbackTitle: dateLabel(date),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dateLabel(date),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 14),
              _InfoLine(label: '视频', value: minutesLabel(day.videoMin)),
              _InfoLine(label: '音频', value: minutesLabel(day.audioMin)),
              _InfoLine(
                label: '计划',
                value: day.requiredCount == 0
                    ? '没有生成计划'
                    : '${day.requiredDone}/${day.requiredCount} · ${statusLabel(day.planStatus)}',
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeatSwatch extends StatelessWidget {
  const _HeatSwatch({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 3),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class _ReportTableCard extends StatelessWidget {
  const _ReportTableCard({
    required this.title,
    required this.columns,
    required this.rows,
  });
  final String title;
  final List<String> columns;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: context.palette.brandPrimary),
        ),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 34,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 40,
              columns: [
                for (final column in columns) DataColumn(label: Text(column)),
              ],
              rows: [
                for (final row in rows)
                  DataRow(
                    cells: [for (final cell in row) DataCell(Text(cell))],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
