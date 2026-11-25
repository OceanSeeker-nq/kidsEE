import 'package:flutter/material.dart';

import '../models_growth.dart';
import '../theme.dart';

/// 报告分享卡片：固定宽度，可直接截图为长图。
///
/// 不含个人信息以外的东西，不上传任何服务。
class ReportShareCard extends StatelessWidget {
  const ReportShareCard({
    super.key,
    required this.childName,
    required this.levelCode,
    required this.summary,
    required this.dateRange,
  });

  final String childName;
  final String levelCode;
  final LearningSummary summary;
  final String dateRange;

  @override
  Widget build(BuildContext context) {
    final t = summary.week.totals;
    return Container(
      width: 720,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFDF8EC), Color(0xFFF2F6E9)],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.lime.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text('🌱', style: TextStyle(fontSize: 24)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$childName 的启蒙报告',
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$levelCode · $dateRange',
                      style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              _Metric(label: '学习词汇', value: '${t.wordsLearned}', unit: '个'),
              _Metric(label: '跟读次数', value: '${t.recordings}', unit: '次'),
              _Metric(label: '取读均分', value: '${t.avgScore}', unit: '分'),
              _Metric(label: '互动次数', value: '${t.interaction}', unit: '次'),
            ],
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '词汇掌握',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: summary.wordsTotal == 0
                              ? 0
                              : summary.wordsMastered / summary.wordsTotal,
                          minHeight: 12,
                          backgroundColor: AppColors.line,
                          valueColor: const AlwaysStoppedAnimation(AppColors.moss),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      '${summary.wordsMastered}/${summary.wordsTotal}',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // 7 天互动柱状图
          SizedBox(
            height: 96,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final d in summary.week.days)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${d.interaction}',
                            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            height: _barHeight(d.interaction),
                            decoration: BoxDecoration(
                              color: d.interaction > 0 ? AppColors.moss : AppColors.line,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            d.date.length >= 10 ? d.date.substring(8) : d.date,
                            style: const TextStyle(fontSize: 10, color: AppColors.inkSoft),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '小芽成长 · 家庭版',
            style: TextStyle(fontSize: 11, color: AppColors.inkSoft.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }

  double _barHeight(int value) {
    final maxVal = summary.week.days
        .map((d) => d.interaction)
        .fold<int>(1, (a, b) => a > b ? a : b);
    return (value / maxVal) * 52 + 4;
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.unit});
  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: AppColors.forest,
                ),
              ),
              const SizedBox(width: 3),
              Text(unit, style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
            ],
          ),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        ],
      ),
    );
  }
}
