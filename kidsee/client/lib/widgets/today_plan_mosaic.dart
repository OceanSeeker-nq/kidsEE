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

    // 原版卡片尺寸（实测，dp）：
    //   宽 250.3 / 高 225.4，卡间距 9.7。
    // 但「宽高」随屏幕密度变，只有**宽高比恒定**（踩坑记录 §七）。
    // 这里按可用高度反推卡宽，保证卡片高度铺满内容区、比例不变。
    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth;
        final availH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;

        // 原版卡宽高比 = 250.3 / 225.4 = 1.110。
        final cardW = availH * UkidsChildRatio.cardAspect;

        // 卡片取「按高反推的宽」和「可用宽」的较小者，防止超宽。
        final w = cardW < availW ? cardW : availW;
        final cardH = w / UkidsChildRatio.cardAspect;

        return SizedBox(
          height: cardH,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            // 原版：第一张卡左边距 ~15dp，卡间距 9.7dp。
            padding: const EdgeInsets.symmetric(
              horizontal: UkidsChildSize.cardPaddingH,
            ),
            itemCount: tasks.length,
            separatorBuilder: (_, _) =>
                const SizedBox(width: UkidsChildSize.shelfItemGap + 4),
            itemBuilder: (context, index) {
              final task = tasks[index];
              return TodayCard(
                task: task,
                width: w,
                height: cardH,
                busy: busy,
                onTap: () => onPlay(task),
                onLongPress:
                    (busy || onSwap == null) ? null : () => onSwap!(task),
              );
            },
          ),
        );
      },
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
    final w = width ?? UkidsChildSize.tabBarWidth;
    final h = height ?? w / UkidsChildRatio.cardAspect;

    return SizedBox(
      width: w,
      height: h,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: busy ? null : onTap,
          onLongPress: busy ? null : onLongPress,
          borderRadius: BorderRadius.circular(UkidsChildRadius.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── 1. 标题行「成长计划 ›」（实测高 29.1dp）────────
              SizedBox(
                height: UkidsChildSize.cardTitleRowHeight,
                child: Row(
                  children: [
                    Expanded(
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
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: UkidsChildSize.moreIconSize + 4,
                      color: UkidsChildColors.inkMuted,
                    ),
                  ],
                ),
              ),

              // ── 2. 圆角封面图（距标题 6dp）──────────────────
              const SizedBox(height: UkidsChildSize.cardCoverMarginTop),
              Expanded(child: _Cover(task: task)),

              // ── 3. 底部文字（距封面 6dp）────────────────────
              const SizedBox(height: UkidsChildSize.cardCoverMarginTop),
              SizedBox(
                height: UkidsChildSize.cardContentHeight,
                child: _CardText(task: task),
              ),

              // ── 完成遮罩（覆盖在封面区）────────────────────
              // 完成遮罩单独用 Stack 叠在封面上，见下方。
            ],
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
      child: SizedBox.expand(
        child: task.coverUrl.isNotEmpty
            ? Image.network(
                task.coverUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _placeholder(),
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : _placeholder(),
              )
            : _placeholder(),
      ),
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
