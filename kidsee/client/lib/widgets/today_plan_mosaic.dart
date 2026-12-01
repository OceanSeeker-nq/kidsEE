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

    // 原版「大封面卡片」固定尺寸（不随屏幕伸缩）：宽 207，高 220。
    final cardW = UkidsChildSize.cardWidth;
    final cardH = UkidsChildSize.cardHeight;

    return SizedBox(
      height: cardH,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 原版：第一张卡左边距 ~49dp，卡间隙 ~10dp。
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

/// 单张今日卡片：**大封面卡片**（原版 `_screenshots/1.jpg` 的真机设计）。
///
/// 这是原版的真实设计语言：**图片是绝对主角**，封面铺满整卡（约 90%），
/// 标题只是一行小字在卡片顶部，IP 名 / 剧集名作为白字压在封面底部。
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
    final w = width ?? UkidsChildSize.cardWidth;
    final h = height ?? UkidsChildSize.cardHeight;

    return SizedBox(
      width: w,
      height: h,
      child: InkWell(
        onTap: busy ? null : onTap,
        onLongPress: busy ? null : onLongPress,
        borderRadius: BorderRadius.circular(UkidsChildRadius.card),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 1. 标题行「成长计划 ›」（卡片顶部，一行小字）──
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
                    size: UkidsChildSize.moreIconSize,
                    color: UkidsChildColors.inkMuted,
                  ),
                ],
              ),
            ),

            // ── 2. 大封面（铺满剩余空间，底部文字压层）──────
            const SizedBox(height: UkidsChildSize.cardCoverMarginTop),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(UkidsChildRadius.cover),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _Cover(task: task),
                    // 底部黑渐变，保证白字可读
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 64,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x00000000),
                              Color(0xCC000000),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // IP 名 + 剧集名 + 播放图标（白字压层）
                    Positioned(
                      left: 12,
                      right: 10,
                      bottom: 10,
                      child: _CardText(task: task),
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

/// 卡片底部文字：IP 名（粗）+ 剧集名（细）+ 右侧图标，白字压封面。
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
                  color: UkidsChildColors.white,
                  height: 1.0,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                line2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: UkidsChildType.cardSubtitle,
                  color: UkidsChildColors.onCoverSecondary,
                  height: 1.0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Icon(
          _iconOf(task),
          size: UkidsChildSize.cardCornerIcon,
          color: UkidsChildColors.white,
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
