/// 今日页卡片 —— 一比一复刻原版小小优趣。
///
/// 原版布局：`decoded_mobile/res/layout/item_child_home_today_item_layout.xml`
///
/// 层级结构（照抄 XML）：
/// ```
/// ConstraintLayout  layout_marginTop=8dp
/// └─ CardView 「阴影层」  W,215:200  bg=#F1EDE5  corner=16
///    └─ ConstraintLayout  marginBottom=10dp        ← 底部露出 10dp 阴影边
///       ├─ CardView 「本体」 fill  round=16 白色
///       ├─ 标题区  左右20dp / 上16dp
///       │   ├─ TextView "成长计划"  18sp  白色
///       │   └─ ImageView more  16dp（贴标题右侧）
///       ├─ CardView 「封面」 左右20dp / 上下8dp  corner=12
///       │   └─ ImageLoadView  scaleType=centerInside
///       ├─ 内容区  左右20dp / 下8dp
///       │   ├─ TextView IP名    14sp 白色     maxLines=1
///       │   ├─ TextView 剧集名  12sp #CCFFFCF7 maxLines=1
///       │   └─ ImageView 方形图标（1:1，右侧）
///       ├─ View 完成遮罩 #80000000
///       └─ ImageView 完成角标 24dp
/// ```
///
/// **关键**：文字是**白色**，直接压在封面上；卡片靠 `#F1EDE5` 的阴影层垫背，
/// 不是靠 `BoxShadow` 画阴影。这是它和我们之前实现最大的区别。
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';

class TodayPlanMosaic extends StatelessWidget {
  const TodayPlanMosaic({
    super.key,
    required this.tasks,
    required this.onPlay,
    this.onSwap,
    this.busy = false,
  });

  final List<PlanTask> tasks;
  final Future<void> Function(PlanTask) onPlay;

  /// 长按卡片换一个内容。
  final Future<void> Function(PlanTask)? onSwap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) return const SizedBox.shrink();

    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(left: 16, right: 16),
      itemCount: tasks.length,
      separatorBuilder: (_, __) => const SizedBox(width: 12),
      itemBuilder: (context, index) {
        final task = tasks[index];
        return TodayCard(
          task: task,
          busy: busy,
          onTap: () => onPlay(task),
          onLongPress: (busy || onSwap == null) ? null : () => onSwap!(task),
        );
      },
    );
  }
}

/// 单张今日卡片（原版 `item_child_home_today_item_layout`）。
class TodayCard extends StatelessWidget {
  const TodayCard({
    super.key,
    required this.task,
    required this.busy,
    required this.onTap,
    this.onLongPress,
    this.width,
  });

  final PlanTask task;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final done = task.done;

    // 原版卡片比例 215:200，这里高度由父级给，宽度按比例反推。
    return SizedBox(
      width: width,
      child: Padding(
        // `layout_marginTop="8.0dip"`
        padding: const EdgeInsets.only(top: 8),
        child: AspectRatio(
          aspectRatio: UkidsChildAspect.todayCard,
          child: _ShadowShell(
            onTap: busy ? null : onTap,
            onLongPress: busy ? null : onLongPress,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // ── 内容（封面铺满整张卡，文字压在上面）──────────
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 标题区：左右 20dp / 上 16dp
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        UkidsChildSize.cardPaddingH,
                        UkidsChildSize.cardTitleMarginTop,
                        UkidsChildSize.cardPaddingH,
                        0,
                      ),
                      child: Row(
                        children: [
                          const Text(
                            '成长计划',
                            style: TextStyle(
                              fontSize: UkidsChildType.cardHeader,
                              fontWeight: FontWeight.w700,
                              color: UkidsChildColors.white,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: UkidsChildSize.moreIconSize,
                            color: UkidsChildColors.white,
                          ),
                        ],
                      ),
                    ),
                    // 封面：左右 20dp / 上下 8dp / 圆角 12
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: UkidsChildSize.cardPaddingH,
                          vertical: UkidsChildSize.cardCoverMarginV,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            UkidsChildRadius.cover,
                          ),
                          child: _Cover(task: task),
                        ),
                      ),
                    ),
                    // 内容区：左右 20dp / 下 8dp
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        UkidsChildSize.cardPaddingH,
                        0,
                        UkidsChildSize.cardPaddingH,
                        UkidsChildSize.cardContentMarginBottom,
                      ),
                      child: _CardText(task: task),
                    ),
                  ],
                ),

                // ── 完成遮罩 + 角标 ────────────────────────────
                if (done) ...[
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: UkidsChildColors.completeMask,
                          borderRadius: BorderRadius.circular(
                            UkidsChildRadius.card,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: UkidsChildSize.cardPaddingH,
                    top: UkidsChildSize.cardTitleMarginTop,
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: UkidsChildSize.completeIcon,
                      color: UkidsChildColors.white,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 阴影层 + 白色本体（原版两层 CardView 叠出来的"露出边"效果）。
class _ShadowShell extends StatelessWidget {
  const _ShadowShell({
    required this.child,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        // 阴影层 `#F1EDE5`
        color: UkidsChildColors.cardShadow,
        borderRadius: BorderRadius.circular(UkidsChildRadius.card),
      ),
      child: Padding(
        // 本体底部内缩 10dp，露出阴影环（XML 的 `layout_marginBottom=10dp`）。
        padding: const EdgeInsets.only(bottom: UkidsChildSize.cardShadowReveal),
        child: Material(
          color: UkidsChildColors.white,
          borderRadius: BorderRadius.circular(UkidsChildRadius.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 封面：有图就 `centerInside` 铺，没图退化成占位。
class _Cover extends StatelessWidget {
  const _Cover({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    if (task.coverUrl.isNotEmpty) {
      return Image.network(
        task.coverUrl,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _placeholder(),
      );
    }
    return _placeholder();
  }

  Widget _placeholder() {
    return Container(
      color: UkidsChildColors.cardBg,
      alignment: Alignment.center,
      child: Icon(
        _iconOf(task),
        size: 32,
        color: UkidsChildColors.ink.withValues(alpha: 0.25),
      ),
    );
  }
}

/// 卡片底部文字：IP 名（14sp 白）+ 剧集名（12sp 80% 白）+ 右侧图标。
class _CardText extends StatelessWidget {
  const _CardText({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    // 原版卡片是「IP 名（大）+ 剧集名（小）」两行。
    // - 视频/音频任务：标题形如「内容名 · 剧集名」，拆成两行；
    // - 词汇/开口任务：没有 IP 概念，第一行用类型名，第二行用说明。
    final String ipName;
    final String episode;
    if (task.isWordTask) {
      ipName = '词汇练习';
      episode = '${task.wordCount} 个词';
    } else if (task.isSpeakTask) {
      ipName = '开口挑战';
      final target = task.targetWord.isEmpty ? '' : task.targetWord;
      episode = target.isEmpty ? '跟读打分' : target;
    } else {
      final parts = task.title.split(' · ');
      ipName = parts.isNotEmpty ? parts.first : task.title;
      episode = parts.length > 1 ? parts.sublist(1).join(' · ') : task.kindLabel;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                ipName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: UkidsChildType.cardTitle,
                  fontWeight: FontWeight.w700,
                  color: UkidsChildColors.white,
                  height: 1.2,
                ),
              ),
              if (episode.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  episode,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: UkidsChildType.cardSubtitle,
                    color: UkidsChildColors.onCoverSecondary,
                    height: 1.2,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 6),
        Icon(
          _iconOf(task),
          size: 20,
          color: UkidsChildColors.white,
        ),
      ],
    );
  }
}

IconData _iconOf(PlanTask task) {
  if (task.isWordTask) return Icons.abc_rounded;
  if (task.isSpeakTask) return Icons.mic_rounded;
  if (task.taskKind == 'listen') return Icons.headphones_rounded;
  return Icons.play_circle_fill_rounded;
}
