/// 今日页卡片 —— 按原版**真机截图 + ui 层级**像素级还原。
///
/// 权威数据源（最高权威）：`_original_screenshots/ui-today.xml`（uiautomator dump）
/// + `_original_screenshots/10-child-today.png`（真机截图，2772×1240 @560dpi，1dp=3.5px）。
///
/// # 原版真实版式（照 ui-today.xml）
///
/// 今日页是**固定画布 + 横向滑动卡片**，没有垂直滚动。
/// 每张卡片（`itemChildTodayCardBgView`，宽 250.3dp）从上到下：
///
/// ```
/// ┌────────────────────────┐
/// │  成长计划            › │  ← itemChildTodayTitleBtn（标题行 29.1dp）
/// │  ┌──────────────────┐ │
/// │  │                  │ │
/// │  │   圆角封面图      │ │  ← itemChildTodayCoverView（内缩 15.1dp）
/// │  │                  │ │
/// │  └──────────────────┘ │
/// │  Super Simple Songs  ▶│  ← itemChildTodayContentLayout
/// │  What's Your Name...  │    （IP 名粗 + 剧集名细 + 右侧图标 24dp）
/// └────────────────────────┘
/// ```
///
/// # 关键事实（之前全做错了）
///
/// 1. **卡片没有白色底**，直接叠在 `#FFFBF4` 背景上。
/// 2. **不是全图封面铺满**：封面是一块「内缩 15.1dp 的圆角图」，
///    上面有标题行（29.1dp），下面有文字行（26.9dp）。
/// 3. 一屏露出 ~3 张卡，第 4 张在屏外，**横向滑动**切换。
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

    // 原版卡片是**固定尺寸**（不随屏幕伸缩）：
    //   卡片宽 206.6 = 封面(84×1.984) + 内缩 20×2
    //   卡片高 182.3 = 标题 39.1 + 间隙 8 + 封面 84 + 间隙 8 + 内容 35.1 + 底部 8
    final cardW = UkidsChildSize.cardCoverHeight * UkidsChildRatio.coverAspect + UkidsChildSize.cardPaddingH * 2;
    final cardH = UkidsChildSize.cardTitleRowHeight +
        UkidsChildSize.cardCoverMarginTop +
        UkidsChildSize.cardCoverHeight +
        UkidsChildSize.cardCoverMarginTop +
        UkidsChildSize.cardContentHeight +
        UkidsChildSize.cardCoverMarginTop;

    return SizedBox(
      height: cardH,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 原版：卡片区左边距 44.3dp，卡间隙 10.3dp。
        padding: EdgeInsets.only(
          left: MediaQuery.sizeOf(context).width * UkidsChildRatio.cardRowLeft,
        ),
        itemCount: tasks.length,
        separatorBuilder: (_, _) => SizedBox(
          width: cardW * UkidsChildRatio.cardGap,
        ),
        itemBuilder: (context, index) {
          final task = tasks[index];
          return TodayCard(
            task: task,
            width: cardW,
            height: cardH,
            busy: busy,
            onTap: () => onPlay(task),
            onLongPress:
                (busy || onSwap == null) ? null : () => onSwap!(task),
          );
        },
      ),
    );
  }
}

/// 单张今日卡片：**标题行 + 圆角封面图 + 底部文字**（无白色底）。
///
/// 这是原版的真实样子（`ui-today.xml` / `10-child-today.png`）：
/// 卡片直接叠在 `#FFFBF4` 背景上，封面图内缩 15.1dp。
class TodayCard extends StatelessWidget {
  const TodayCard({
    super.key,
    required this.task,
    required this.busy,
    required this.onTap,
    this.onLongPress,
    this.width,
    this.height,
  });

  final PlanTask task;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    // 卡片是「内容驱动」的固定尺寸（与屏幕密度无关），内部各段都是固定 dp：
    //   标题行 39.1 + 间隙 8 + 封面 84 + 间隙 8 + 内容 35.1 + 底部留白 8 = 182.2
    //   封面宽 = 高 84 × 宽高比 1.984 = 166.6，卡片宽 = 封面宽 + 内缩 20×2。
    final w = width ?? (UkidsChildSize.cardCoverHeight * UkidsChildRatio.coverAspect + UkidsChildSize.cardPaddingH * 2);
    final h = height ??
        (UkidsChildSize.cardTitleRowHeight +
            UkidsChildSize.cardCoverMarginTop +
            UkidsChildSize.cardCoverHeight +
            UkidsChildSize.cardCoverMarginTop +
            UkidsChildSize.cardContentHeight +
            UkidsChildSize.cardCoverMarginTop);

    return SizedBox(
      width: w,
      height: h,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: busy ? null : onTap,
          onLongPress: busy ? null : onLongPress,
          borderRadius: BorderRadius.circular(UkidsChildRadius.card),
          // 内容区左右内缩 20dp（原版 69.4 - 49.4）。
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: UkidsChildSize.cardPaddingH,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── 1. 标题行「成长计划 ›」（实测高 39.1dp）────
                SizedBox(
                  height: UkidsChildSize.cardTitleRowHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _titleOf(task),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: UkidsChildType.cardHeader,
                              fontWeight: FontWeight.w700,
                              fontFamily: UkidsChildFont.bold,
                              color: UkidsChildColors.ink,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: UkidsChildSize.moreIconSize,
                        color: UkidsChildColors.inkMuted,
                      ),
                    ],
                  ),
                ),

                // ── 2. 圆角封面图（距标题 8dp，固定高 84dp）────
                const SizedBox(height: UkidsChildSize.cardCoverMarginTop),
                AspectRatio(
                  aspectRatio: UkidsChildRatio.coverAspect,
                  child: _Cover(task: task),
                ),

                // ── 3. 底部文字（距封面 8dp，高 35.1dp）───────
                const SizedBox(height: UkidsChildSize.cardCoverMarginTop),
                SizedBox(
                  height: UkidsChildSize.cardContentHeight,
                  child: _CardText(task: task),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面：圆角、铺满其 Expanded 区域。
class _Cover extends StatelessWidget {
  const _Cover({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(UkidsChildRadius.cover),
      child: task.coverUrl.isNotEmpty
          ? Image.network(
              task.coverUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _placeholder(),
              loadingBuilder: (context, child, progress) =>
                  progress == null ? child : _placeholder(),
            )
          : _placeholder(),
    );
  }

  Widget _placeholder() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            UkidsChildColors.cardBg,
            UkidsChildColors.shimmer,
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        _iconOf(task),
        size: 36,
        color: UkidsChildColors.ink.withValues(alpha: 0.2),
      ),
    );
  }
}

/// 卡片底部文字：IP 名（粗）+ 剧集名（细）+ 右侧图标。
class _CardText extends StatelessWidget {
  const _CardText({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    final (line1, line2) = _linesOf(task);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                line1,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: UkidsChildType.cardTitle,
                  fontWeight: FontWeight.w700,
                  fontFamily: UkidsChildFont.bold,
                  color: UkidsChildColors.ink,
                  height: 1.0,
                ),
              ),
              Text(
                line2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: UkidsChildType.cardSubtitle,
                  color: UkidsChildColors.inkMuted,
                  height: 1.0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: UkidsChildSize.cardCornerIcon,
          height: UkidsChildSize.cardCornerIcon,
          child: Icon(
            _iconOf(task),
            size: UkidsChildSize.cardCornerIcon,
            color: UkidsChildColors.ink,
          ),
        ),
      ],
    );
  }
}

/// 卡片标题：原版是「成长计划 / 拓展动画 / 熏听复习 / 开口挑战」。
String _titleOf(PlanTask task) {
  if (task.isWordTask) return '词汇练习';
  if (task.isSpeakTask) return '开口挑战';
  if (task.taskKind == 'listen') return '熏听复习';
  if (task.role == 'expand') return '拓展动画';
  return '成长计划';
}

/// 卡片底部两行文字。
(String, String) _linesOf(PlanTask task) {
  if (task.isWordTask) {
    return ('词汇练习', '${task.wordCount} 个词');
  }
  if (task.isSpeakTask) {
    return (
      '先看后读，更好记',
      task.targetWord.isEmpty ? '有收获词卡才能练习~' : task.targetWord,
    );
  }
  final parts = task.title.split(' · ');
  final ip = parts.isNotEmpty ? parts.first : task.title;
  final episode = parts.length > 1 ? parts.sublist(1).join(' · ') : '';
  return (ip, episode);
}

IconData _iconOf(PlanTask task) {
  if (task.isWordTask) return Icons.abc_rounded;
  if (task.isSpeakTask) return Icons.mic_rounded;
  if (task.taskKind == 'listen') return Icons.headphones_rounded;
  return Icons.play_circle_fill_rounded;
}
