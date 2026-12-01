/// 今日页卡片 —— 对齐参考图 `微信图片_20261201203718`（用户指定的一比一目标）。
///
/// 版式（每张卡）：
///
/// ```
/// ┌────────────────────────┐  ← 整卡纯色底 + 16 圆角，无黑色渐变
/// │ 成长计划             › │  ← 标题行：白字粗体 + 右侧箭头
/// │ ┌────────────────────┐ │
/// │ │                    │ │  ← 图区：内缩 + 10 圆角，嵌在卡色里
/// │ └────────────────────┘ │
/// │ Super Simple Songs  ▣  │  ← IP 名（白粗）+ 剧集名（白细）+ 右下角图标
/// │ Where Is Baby          │
/// └────────────────────────┘
/// ```
///
/// 和旧实现的差别：以前是「白底 + 标题黑字 + 封面铺满整卡 + 底部黑渐变白字」，
/// 现在是「卡色铺满 + 标题白字 + 封面内缩 + 文字直接压在卡色上」。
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

    // 卡片固定尺寸（不随屏幕伸缩）。
    final cardW = UkidsChildSize.cardWidth;
    final cardH = UkidsChildSize.cardHeight;

    return SizedBox(
      // 高度 = 卡片本体 + 底部投影留白，否则列表会把卡片下方的阴影裁掉，
      // 悬浮感就没了。
      height: cardH + UkidsChildSize.cardShadowRoom,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 阴影要能画到卡片边界外，不能被滚动视口裁掉。
        clipBehavior: Clip.none,
        // 第一张卡左边距按屏宽比例，卡间隙同比例。
        padding: EdgeInsets.only(
          left: MediaQuery.sizeOf(context).width * UkidsChildRatio.cardRowLeft,
        ),
        itemCount: tasks.length,
        separatorBuilder: (_, _) => SizedBox(
          width: cardW * UkidsChildRatio.cardGap,
        ),
        itemBuilder: (context, index) {
          final task = tasks[index];
          return Padding(
            padding: const EdgeInsets.only(
              bottom: UkidsChildSize.cardShadowRoom,
            ),
            child: TodayCard(
              task: task,
              width: cardW,
              height: cardH,
              busy: busy,
              onTap: () => onPlay(task),
              onLongPress:
                  (busy || onSwap == null) ? null : () => onSwap!(task),
            ),
          );
        },
      ),
    );
  }
}

/// 单张今日卡片：整卡纯色 + 内嵌图区 + 白字，并做「悬浮」质感。
///
/// 立体感是叠出来的，不是一块平铺色：
/// 1. 左上偏亮 → 右下偏暗的轻微渐变，模拟一束光照在卡面上
/// 2. 卡片本色的柔和彩色投影，让卡「浮」在米色背景上
/// 3. 贴地处一圈更实的中性阴影，制造接触感（否则像飘在空中）
/// 4. 按下时整体缩一点再回弹，手指按下去有回应
class TodayCard extends StatefulWidget {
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
  State<TodayCard> createState() => _TodayCardState();
}

class _TodayCardState extends State<TodayCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final w = widget.width ?? UkidsChildSize.cardWidth;
    final h = widget.height ?? UkidsChildSize.cardHeight;
    final tone = _toneOf(task);
    final (line1, line2) = _linesOf(task);
    final radius = BorderRadius.circular(UkidsChildRadius.card);

    return SizedBox(
      width: w,
      height: h,
      child: AnimatedScale(
        scale: _pressed ? 0.965 : 1,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOut,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(tone.bg, Colors.white, 0.13)!,
                tone.bg,
                Color.lerp(tone.bg, Colors.black, 0.07)!,
              ],
              stops: const [0, 0.52, 1],
            ),
            boxShadow: [
              // 彩色投影：用卡片本色压深，比纯黑柔和，儿童向更好看。
              BoxShadow(
                color: tone.shadow.withValues(alpha: 0.42),
                blurRadius: 18,
                offset: const Offset(0, 9),
                spreadRadius: -4,
              ),
              // 贴地阴影：让卡「坐」在背景上。
              BoxShadow(
                color: const Color(0x1F000000),
                blurRadius: 5,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.busy ? null : widget.onTap,
              onLongPress: widget.busy ? null : widget.onLongPress,
              onHighlightChanged: (value) {
                if (_pressed != value) setState(() => _pressed = value);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── 标题行「成长计划 ›」─────────────────
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _titleOf(task),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: UkidsChildType.cardHeader,
                              fontWeight: FontWeight.w800,
                              fontFamily: UkidsChildFont.bold,
                              color: tone.fg,
                              height: 1.15,
                              shadows: [
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.14),
                                  blurRadius: 2,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: tone.fg.withValues(alpha: 0.9),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // ── 内嵌图区：外圈描边 + 自身投影，做出「嵌进去」的层次 ──
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x26000000),
                              blurRadius: 8,
                              offset: Offset(0, 3),
                              spreadRadius: -2,
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox.expand(child: _Cover(task: task)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // ── IP 名 / 剧集名 + 右下角图标 ─────────────
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                line1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: UkidsChildType.cardTitle,
                                  fontWeight: FontWeight.w800,
                                  fontFamily: UkidsChildFont.bold,
                                  color: tone.fg,
                                  height: 1.15,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withValues(alpha: 0.14),
                                      blurRadius: 2,
                                      offset: const Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                line2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: UkidsChildType.cardSubtitle,
                                  color: tone.subFg,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        _CornerIcon(task: task, tone: tone),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面：铺满内嵌图区。
class _Cover extends StatelessWidget {
  const _Cover({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    if (task.coverUrl.isEmpty) return _placeholder();
    return Image.network(
      task.coverUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => _placeholder(),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : _placeholder(),
    );
  }

  Widget _placeholder() {
    return ColoredBox(
      color: Colors.white.withValues(alpha: 0.22),
      child: Center(
        child: Icon(
          _iconOf(task),
          size: 34,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

/// 右下角图标：播放类用「白圆 + 卡色三角」，其余直接白色线条图标。
class _CornerIcon extends StatelessWidget {
  const _CornerIcon({required this.task, required this.tone});

  final PlanTask task;
  final _CardTone tone;

  @override
  Widget build(BuildContext context) {
    if (_isPlayable(task)) {
      return Container(
        width: 26,
        height: 26,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.play_arrow_rounded,
          size: 19,
          color: tone.bg,
        ),
      );
    }
    return Icon(_iconOf(task), size: 24, color: tone.fg);
  }
}

/// 卡片配色：按任务类型取整卡底色。
class _CardTone {
  const _CardTone(this.bg, this.fg, this.subFg);

  final Color bg;
  final Color fg;
  final Color subFg;

  /// 投影色：卡片本色压深，做彩色阴影。纯黑投影在米色背景上会发灰发脏。
  Color get shadow => Color.lerp(bg, const Color(0xFF20241C), 0.42)!;
}

const _toneGrowth = _CardTone(
  Color(0xFF8AC53E),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneExpand = _CardTone(
  Color(0xFF1FC3A3),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneListen = _CardTone(
  Color(0xFF4A6AD8),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneSpeak = _CardTone(
  Color(0xFF79C6F0),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneWords = _CardTone(
  Color(0xFFEDE9E1),
  UkidsChildColors.ink,
  Color(0xFF6E6A66),
);

_CardTone _toneOf(PlanTask task) {
  if (task.isWordTask) return _toneWords;
  if (task.isSpeakTask) return _toneSpeak;
  if (task.taskKind == 'listen') return _toneListen;
  if (task.role == 'expand') return _toneExpand;
  return _toneGrowth;
}

/// 卡片标题：成长计划 / 拓展动画 / 熏听复习 / 开口挑战 / 词汇练习。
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

/// 哪些卡片用「白圆 + 三角」的播放角标。
bool _isPlayable(PlanTask task) {
  if (task.isWordTask || task.isSpeakTask) return false;
  if (task.taskKind == 'listen') return false;
  return true;
}

IconData _iconOf(PlanTask task) {
  if (task.isWordTask) return Icons.abc_rounded;
  if (task.isSpeakTask) return Icons.mic_rounded;
  if (task.taskKind == 'listen') return Icons.headphones_rounded;
  if (task.role == 'expand') return Icons.play_arrow_rounded;
  return Icons.graphic_eq_rounded;
}
