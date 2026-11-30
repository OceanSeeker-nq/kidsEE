import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models_growth.dart';
import '../responsive.dart';
import '../share_image.dart';
import '../theme.dart';
import '../widgets.dart';
import 'report_share_card.dart';

/// 启蒙报告：词汇 / 跟读 / 互动三个学习维度。
///
/// 与原有的「时长报告」互补：这里回答「学得怎么样」，
/// 时长报告回答「学了多久」。
class LearningReportScreen extends StatefulWidget {
  const LearningReportScreen({super.key, this.profileId});

  final String? profileId;

  @override
  State<LearningReportScreen> createState() => _LearningReportScreenState();
}

class _LearningReportScreenState extends State<LearningReportScreen> {
  LearningSummary? _summary;
  bool _loading = true;
  bool _exporting = false;
  String? _error;
  bool _started = false;
  final GlobalKey _shareKey = GlobalKey();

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
    final id = widget.profileId ?? state.activeProfile?.id;
    if (id == null) return;
    setState(() {
      _loading = _summary == null;
      _error = null;
    });
    try {
      // 单机：本地 `report.learningReport` 返回 `Map<String, Object?>`，
      // 键名与后端 `/report/learning` 完全一致，这里转成 dynamic 后再喂模型。
      final data = Map<String, dynamic>.from(
        await (await localApp(context)).report.learningReport(id),
      );
      if (!mounted) return;
      setState(() {
        _summary = LearningSummary.fromJson(data);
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

  /// 生成分享长图：把 [ReportShareCard] 离屏渲染成 PNG，再交给系统保存。
  ///
  /// 卡片本身不进入可视树（用 Offstage + RepaintBoundary 的方式也无法保证
  /// 首帧就绪），所以走 [Overlay] 插入一个 0 透明度的浮层，等两帧后截图，
  /// 无论成败都会移除浮层。
  Future<void> _exportShareImage(LearningSummary summary) async {
    if (_exporting) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    setState(() => _exporting = true);
    OverlayEntry? entry;
    try {
      final state = AppScope.read(context);
      final card = RepaintBoundary(
        key: _shareKey,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.noScaling),
          child: DefaultTextStyle(
            style: TextStyle(
              fontFamily: 'Microsoft YaHei',
              color: context.palette.textPrimary,
            ),
            child: ReportShareCard(
              childName: state.displayName,
              levelCode: state.activeProfile?.level?.code ?? '',
              summary: summary,
              dateRange: '${summary.week.startDate} ~ ${summary.week.endDate}',
            ),
          ),
        ),
      );
      entry = OverlayEntry(
        builder: (_) => Positioned(
          left: -kShareImageWidth - 40,
          top: 0,
          child: IgnorePointer(
            child: Material(
              type: MaterialType.transparency,
              child: card,
            ),
          ),
        ),
      );
      overlay.insert(entry);
      // 等布局 + 绘制完成
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      final bytes = await captureWidget(_shareKey);
      if (bytes == null || bytes.isEmpty) {
        throw StateError('分享图渲染失败');
      }
      final uri = await FilePicker.saveFile(
        fileName: '启蒙报告-${state.displayName}-${todayIso()}.png',
        bytes: bytes,
        mimeType: 'image/png',
        dialogTitle: '保存报告分享图',
      );
      if (!mounted) return;
      if (uri != null) showAppSnack(context, '分享图已保存');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      entry?.remove();
      entry?.dispose();
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;
    final s = _summary;

    return Scaffold(
      backgroundColor: context.palette.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: context.palette.textPrimary),
        ),
        title: Text('启蒙报告', style: theme.textTheme.headlineSmall),
        actions: [
          if (s != null)
            TextButton.icon(
              onPressed: _exporting ? null : () => _exportShareImage(s),
              icon: _exporting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('生成分享图'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading && s == null
          ? const LoadingView(message: '正在汇总学习数据…')
          : _error != null && s == null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                    children: [
                      if (s != null) ...[
                        SectionHeader(
                          title: '本周收获',
                          subtitle: '${s.week.startDate} ~ ${s.week.endDate}',
                          icon: Icons.insights_rounded,
                        ),
                        const SizedBox(height: 12),
                        _WeekTotals(totals: s.week.totals),
                        const SizedBox(height: 22),
                        SectionHeader(
                          title: '词汇',
                          subtitle: '掌握 ${s.wordsMastered} / 接触 ${s.wordsTotal}',
                          icon: Icons.abc_rounded,
                        ),
                        const SizedBox(height: 12),
                        _WordsCard(summary: s),
                        const SizedBox(height: 22),
                        SectionHeader(
                          title: '开口',
                          subtitle: '共 ${s.speakingTotal} 次跟读',
                          icon: Icons.mic_rounded,
                        ),
                        const SizedBox(height: 12),
                        _SpeakingCard(summary: s),
                        const SizedBox(height: 22),
                        SectionHeader(
                          title: '每日趋势',
                          subtitle: '最近 7 天',
                          icon: Icons.show_chart_rounded,
                        ),
                        const SizedBox(height: 12),
                        _TrendChart(days: s.week.days),
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _WeekTotals extends StatelessWidget {
  const _WeekTotals({required this.totals});
  final LearningTotals totals;

  @override
  Widget build(BuildContext context) {
    return StatGrid(
      children: [
        StatTile(
          value: '${totals.wordsLearned}',
          label: '学习词汇',
          icon: Icons.auto_stories_rounded,
          color: context.palette.categoryPurple,
        ),
        StatTile(
          value: '${totals.recordings}',
          label: '跟读次数',
          icon: Icons.mic_rounded,
          color: context.palette.error,
        ),
        StatTile(
          value: '${totals.interaction}',
          label: '互动次数',
          icon: Icons.touch_app_rounded,
          color: context.palette.brandPrimary,
        ),
        StatTile(
          value: '${totals.avgScore}',
          label: '跟读均分',
          icon: Icons.grade_rounded,
          color: AppColors.chartVideo,
        ),
      ],
    );
  }
}

class _WordsCard extends StatelessWidget {
  const _WordsCard({required this.summary});
  final LearningSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = summary.wordsTotal == 0 ? 1 : summary.wordsTotal;
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _MiniStat(
                  label: '已掌握',
                  value: summary.wordsMastered,
                  color: context.palette.brandPrimary,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  label: '学习中',
                  value: summary.wordsLearning,
                  color: context.palette.categoryPurple,
                ),
              ),
              Expanded(
                child: _MiniStat(
                  label: '待复习',
                  value: summary.today.wordsDue,
                  color: context.palette.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          AppProgressBar(value: summary.wordsMastered / total, height: 8),
          const SizedBox(height: 6),
          Text(
            '词汇掌握度 ${(summary.wordsMastered / total * 100).round()}%',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _SpeakingCard extends StatelessWidget {
  const _SpeakingCard({required this.summary});
  final LearningSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.palette.error.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '${summary.speakingAvg}',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: context.palette.error,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('平均开口分', style: theme.textTheme.titleSmall),
                const SizedBox(height: 3),
                Text(
                  summary.speakingTotal == 0
                      ? '还没有录音，去词句库跟读试试'
                      : '共 ${summary.speakingTotal} 次录音，平均 ${summary.speakingAvg} 分',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, required this.color});
  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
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

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.days});
  final List<LearningDay> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (days.isEmpty) {
      return const EmptyState(
        title: '还没有数据',
        message: '完成一天的学习后就会有趋势图。',
        icon: Icons.bar_chart_rounded,
      );
    }
    final maxVal = days
        .map((d) => d.interaction)
        .fold<int>(1, (a, b) => a > b ? a : b);

    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: SizedBox(
        height: 120,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final d in days)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        '${d.interaction}',
                        style: theme.textTheme.labelSmall,
                      ),
                      SizedBox(height: 3),
                      Container(
                        height: (d.interaction / maxVal) * 72 + 4,
                        decoration: BoxDecoration(
                          color: d.interaction > 0 ? context.palette.success : context.palette.borderDefault,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        d.date.length >= 10 ? d.date.substring(8) : d.date,
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
