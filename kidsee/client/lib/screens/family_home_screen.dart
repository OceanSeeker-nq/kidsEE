import 'package:flutter/material.dart';

import '../local/local_mode.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 家庭主页（阶段 5 · D2）：一屏看清全家今天的情况。
///
/// 与「我的」Tab 的区别：
///   - 「我的」管账号和入口，偏设置
///   - 这里偏「看」：每个孩子今天学了多久、完成多少、有没有需要注意的
class FamilyHomeScreen extends StatefulWidget {
  const FamilyHomeScreen({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  @override
  State<FamilyHomeScreen> createState() => _FamilyHomeScreenState();
}

class _FamilyHomeScreenState extends State<FamilyHomeScreen> {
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
      // 单机没有多家长账号，也没有"本周全家伙同"这类跨家庭聚合，
      // 所以走 familyOverviewShell()：只保证「有哪些孩子」+ 人口计数正确，
      // 每个孩子的 plan / quota / wordsDue / speaking / growth 全部返回空值。
      // 页面会用 `?? 0` 渲染成「今天还没有计划 / 0 分」，是优雅的空态。
      final data = await (await localApp(context)).settings.familyOverviewShell();
      if (!mounted) return;
      setState(() {
        _data = data;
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
    final r = Responsive.of(context);
    final pad = r.pagePadding;
    final d = _data;

    if (_loading) {
      return PageFrame(child: LoadingView(message: '正在汇总全家数据…'));
    }
    if (_error != null && d == null) {
      return PageFrame(child: ErrorView(message: _error!, onRetry: _load));
    }

    final children = (d?['children'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final alerts = (d?['alerts'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final week = Map<String, dynamic>.from(d?['week'] as Map? ?? {});

    return PageFrame(
      child: RefreshIndicator(
        onRefresh: _load,
        color: context.palette.success,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 20, pad, 36),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('家庭主页', style: theme.textTheme.displaySmall),
                      const SizedBox(height: 4),
                      Text(
                        asString(d?['family']?['name'], '我的家庭'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                // 打开时就是最新数据，这里只是让家长能手动刷
                IconButton(
                  tooltip: '刷新',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 全家伙同
            SectionHeader(
              title: '本周全家伙同',
              subtitle: asString(d?['date']),
              icon: Icons.insights_rounded,
            ),
            const SizedBox(height: 12),
            StatGrid(
              children: [
                StatTile(
                  value: '${week['videoMin'] ?? 0}',
                  label: '看视频（分钟）',
                  icon: Icons.ondemand_video_rounded,
                  color: context.palette.categoryPurple,
                ),
                StatTile(
                  value: '${week['audioMin'] ?? 0}',
                  label: '听音频（分钟）',
                  icon: Icons.headphones_rounded,
                  color: context.palette.error,
                ),
                StatTile(
                  value: '${week['completedDays'] ?? 0}',
                  label: '完成天数',
                  icon: Icons.check_circle_rounded,
                  color: context.palette.brandPrimary,
                ),
                StatTile(
                  value: '${d?['childCount'] ?? 0}',
                  label: '孩子档案',
                  icon: Icons.child_care_rounded,
                  color: AppColors.chartVideo,
                ),
              ],
            ),
            const SizedBox(height: 22),

            // 需要注意
            if (alerts.isNotEmpty) ...[
              SectionHeader(
                title: '需要留意',
                subtitle: '${alerts.length} 条',
                icon: Icons.notifications_active_rounded,
              ),
              const SizedBox(height: 12),
              SoftCard(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    for (var i = 0; i < alerts.length; i++) ...[
                      if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                      _AlertRow(alert: alerts[i]),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 22),
            ],

            // 每个孩子
            SectionHeader(
              title: '孩子们今天',
              subtitle: children.isEmpty ? '还没有档案' : '${children.length} 个档案',
              icon: Icons.child_care_rounded,
              action: widget.onOpenSettings == null
                  ? null
                  : TextButton.icon(
                      onPressed: widget.onOpenSettings,
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('管理'),
                    ),
            ),
            const SizedBox(height: 12),
            if (children.isEmpty)
              const SoftCard(
                child: EmptyState(
                  title: '还没有孩子档案',
                  message: '先添加一个孩子，才看得到每天的学习情况。',
                  icon: Icons.child_care_rounded,
                ),
              )
            else
              for (final child in children)
                _ChildOverviewCard(child: child),
          ],
        ),
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.alert});
  final Map<String, dynamic> alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final warn = asString(alert['level']) == 'warn';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            warn ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
            size: 20,
            color: warn ? context.palette.error : context.palette.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              asString(alert['message']),
              style: theme.textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChildOverviewCard extends StatelessWidget {
  const _ChildOverviewCard({required this.child});
  final Map<String, dynamic> child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final profile = Map<String, dynamic>.from(child['profile'] as Map? ?? {});
    final name = asString(profile['name'], '孩子');
    final avatar = asString(profile['avatar'], '🌱');
    final levelCode = asString(profile['levelCode']);
    final plan = child['plan'] is Map ? Map<String, dynamic>.from(child['plan'] as Map) : null;

    final requiredDone = asInt(plan?['requiredDone']);
    final requiredCount = asInt(plan?['requiredCount']);
    final progress = requiredCount == 0 ? 0.0 : requiredDone / requiredCount;
    final exhausted = asBool(child['quotaExhausted']);
    final remainingVideo = asInt(child['remainingVideoMin'], -1);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SoftCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.brandSubtle,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Text(avatar, style: const TextStyle(fontSize: 20)),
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
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (levelCode.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Pill(label: levelCode, color: p.brandPrimary, compact: true),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        requiredCount == 0
                            ? '今天还没有计划'
                            : '今日计划 $requiredDone/$requiredCount',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                if (exhausted)
                  Pill(
                    label: '时长用完',
                    color: p.error,
                    compact: true,
                  )
                else if (remainingVideo >= 0)
                  Pill(label: '剩 $remainingVideo 分', color: p.success, compact: true),
              ],
            ),
            const SizedBox(height: 12),
            if (requiredCount > 0) ...[
              AppProgressBar(value: progress, height: 7),
              const SizedBox(height: 10),
            ],
            // 三个小指标
            Row(
              children: [
                _MiniStat(
                  icon: Icons.ondemand_video_rounded,
                  label: '看了',
                  value: '${child['videoMin'] ?? 0} 分',
                ),
                _MiniStat(
                  icon: Icons.headphones_rounded,
                  label: '听了',
                  value: '${child['audioMin'] ?? 0} 分',
                ),
                _MiniStat(
                  icon: Icons.abc_rounded,
                  label: '待复习',
                  value: '${child['wordsDue'] ?? 0} 词',
                ),
                _MiniStat(
                  icon: Icons.mic_rounded,
                  label: '开口',
                  value: '${child['speakingCount'] ?? 0} 次',
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                // 三个小指标是**数据图标**：绿色=成长、金色=币、珊瑚=分数。
                // 金色与珊瑚在深底上偏暗，深色下换成更亮的 accent/error。
                Icon(Icons.park_rounded, size: 15, color: p.success),
                const SizedBox(width: 4),
                Text('树 ${child['treeLevel'] ?? 0} 级', style: theme.textTheme.labelSmall),
                const SizedBox(width: 14),
                Icon(Icons.savings_rounded, size: 15, color: AppColors.chartVideo),
                const SizedBox(width: 4),
                Text('${child['coins'] ?? 0} 币', style: theme.textTheme.labelSmall),
                if (asInt(child['speakingAvg']) > 0) ...[
                  const SizedBox(width: 14),
                  Icon(
                    Icons.grade_rounded,
                    size: 15,
                    color: p.error,
                  ),
                  const SizedBox(width: 4),
                  Text('开口 ${child['speakingAvg']} 分', style: theme.textTheme.labelSmall),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: context.palette.textSecondary),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
