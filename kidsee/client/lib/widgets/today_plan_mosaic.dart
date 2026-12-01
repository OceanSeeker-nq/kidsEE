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

/// 今日页的一张卡 = 一个**分类**，不是一集内容。
///
/// 原版就是这样：Today 上固定四张卡（成长计划 / 拓展动画 / 熏听复习 /
/// 开口挑战），每张卡代表一组视频；点标题进列表，点内容才开始播。
/// 以前我们把每个 task 各画一张卡，于是出现三张一模一样的「成长计划」。
class PlanGroup {
  const PlanGroup({
    required this.kind,
    required this.title,
    required this.tasks,
  });

  final String kind;
  final String title;
  final List<PlanTask> tasks;

  /// 代表这一组出现在 Today 卡上的那一条（优先取没看完的）。
  PlanTask get lead {
    for (final t in tasks) {
      if (!t.done) return t;
    }
    return tasks.first;
  }

  int get count => tasks.length;

  /// 按分类把任务分组，顺序与原版一致。
  static List<PlanGroup> fromTasks(List<PlanTask> tasks) {
    final buckets = <String, List<PlanTask>>{};
    for (final t in tasks) {
      buckets.putIfAbsent(kindOfTask(t), () => <PlanTask>[]).add(t);
    }
    const order = ['growth', 'expand', 'listen', 'speak', 'word'];
    final groups = <PlanGroup>[];
    for (final kind in order) {
      final list = buckets.remove(kind);
      if (list == null || list.isEmpty) continue;
      groups.add(PlanGroup(kind: kind, title: titleOfKind(kind), tasks: list));
    }
    buckets.forEach((kind, list) {
      groups.add(PlanGroup(kind: kind, title: titleOfKind(kind), tasks: list));
    });
    return groups;
  }
}

/// 任务归属哪一类。
String kindOfTask(PlanTask task) {
  if (task.isWordTask) return 'word';
  if (task.isSpeakTask) return 'speak';
  if (task.taskKind == 'listen') return 'listen';
  if (task.role == 'expand') return 'expand';
  return 'growth';
}

/// 分类中文名。
String titleOfKind(String kind) {
  switch (kind) {
    case 'word':
      return '词汇练习';
    case 'speak':
      return '开口挑战';
    case 'listen':
      return '熏听复习';
    case 'expand':
      return '拓展动画';
    default:
      return '成长计划';
  }
}

class TodayPlanMosaic extends StatelessWidget {
  const TodayPlanMosaic({
    super.key,
    required this.groups,
    required this.onOpenGroup,
    required this.onPlayGroup,
    this.onSwap,
    this.busy = false,
  });

  final List<PlanGroup> groups;

  /// 点标题行：进入该分类的列表页。
  final Future<void> Function(PlanGroup) onOpenGroup;

  /// 点卡片内容：直接开始播这一组（从第一条起，顺序播放）。
  final Future<void> Function(PlanGroup) onPlayGroup;

  /// 长按卡片换一个内容。
  final Future<void> Function(PlanTask)? onSwap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();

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
        itemCount: groups.length,
        separatorBuilder: (_, _) => SizedBox(
          width: cardW * UkidsChildRatio.cardGap,
        ),
        itemBuilder: (context, index) {
          final group = groups[index];
          return Padding(
            padding: const EdgeInsets.only(
              bottom: UkidsChildSize.cardShadowRoom,
            ),
            child: TodayCard(
              group: group,
              width: cardW,
              height: cardH,
              busy: busy,
              onOpenGroup: () => onOpenGroup(group),
              onTap: () => onPlayGroup(group),
              onLongPress: (busy || onSwap == null)
                  ? null
                  : () => onSwap!(group.lead),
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
    required this.group,
    required this.busy,
    required this.onTap,
    required this.onOpenGroup,
    this.onLongPress,
    this.width,
    this.height,
  });

  final PlanGroup group;
  final bool busy;

  /// 点卡片内容：直接播这一组。
  final VoidCallback onTap;

  /// 点标题行：进这一组的列表页。
  final VoidCallback onOpenGroup;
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
    final group = widget.group;
    final task = group.lead;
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
            // 只留一点点明暗差：左上受光亮、右下略沉。
            // 差值太大会像塑料积木，儿童向的卡片应该是柔和、饱满的色块。
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(tone.bg, Colors.white, 0.04)!,
                tone.bg,
                Color.lerp(tone.bg, Colors.black, 0.03)!,
              ],
              stops: const [0, 0.55, 1],
            ),
            boxShadow: [
              // 原版最关键的立体结构：卡片下面垫一层"同色更深"的实体边，
              // 像一块有厚度的积木浮在米色背景上。这一层必须接近锐边
              //（blur 很小），做成大模糊就变成普通投影、立刻变平庸。
              BoxShadow(
                color: tone.shadow,
                blurRadius: 1.5,
                offset: const Offset(0, 7),
              ),
              // 真正的落地柔影，很淡，只负责把卡片和背景分开。
              BoxShadow(
                color: tone.shadow.withValues(alpha: 0.20),
                blurRadius: 18,
                offset: const Offset(0, 16),
                spreadRadius: -4,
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
                // 按参考图量出来的比例：左右缩进约占卡宽 8%，
                // 标题上方留白约 6%，底部留白约 7%。
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── 标题行「成长计划 ›」：点这里进分类列表 ──────
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.busy ? null : widget.onOpenGroup,
                      child: Row(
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
                    ),
                    const SizedBox(height: 6),

                    // ── 内嵌图区：纯圆角，不加投影。
                    // 参考图里图片是平贴在卡色上的，多一层影反而把卡切碎了。
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox.expand(child: _Cover(task: task)),
                      ),
                    ),
                    const SizedBox(height: 10),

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
  Color(0xFF7DC242),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneExpand = _CardTone(
  Color(0xFF22C3A3),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneListen = _CardTone(
  Color(0xFF4A63D8),
  UkidsChildColors.white,
  Color(0xF2FFFFFF),
);
const _toneSpeak = _CardTone(
  Color(0xFF5CB8EF),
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
