/// 分类列表页 —— 从今日页某张卡的**标题**点进来。
///
/// 对应原版：点「成长计划 ›」进入这一组的视频列表，右侧还有
/// 「一键熏听」「词汇练习」两个圆入口。
///
/// 交互约定：
/// - 点视频 → 从该条开始播，队列是整组，播完自动接下一集；
/// - 退出播放 → pop 回本页（播放页是压在本页之上的），
///   所以孩子看到的是"回到刚才的列表"，而不是被踢回 Today。
///
/// 视觉约定（与 Today 卡「同源但不同形」）：
/// - Today 卡是「几张横向大卡」，这里是「一列纵向卡片」，但共享同一套
///   「3D 悬浮」语言：卡片本体渐变 + 同色更深实体边 + 落地柔影，
///   封面同样内缩 + 圆角 + 铺满（BoxFit.cover），文字白字压在卡色上。
/// - 区别：这里的卡片是「窄条」横排（封面在左、文字在右），不是 Today 的
///   竖版大封面；开关/圆入口移到顶部工具条，不挤在卡片列表里。
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';
import '../widgets.dart';
import '../widgets/today_plan_mosaic.dart';

class PlanGroupScreen extends StatelessWidget {
  const PlanGroupScreen({super.key, required this.group, required this.onPlay});

  final PlanGroup group;

  /// 播某一条（队列由调用方按整组塞给播放器）。
  final Future<void> Function(PlanTask task) onPlay;

  @override
  Widget build(BuildContext context) {
    final tasks = group.tasks;
    final accent = _accentOf(group.kind);

    PlanTask? listenTask;
    PlanTask? wordTask;
    for (final t in tasks) {
      if (listenTask == null && t.taskKind == 'listen') listenTask = t;
      if (wordTask == null && t.isWordTask) wordTask = t;
    }

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(accent, Colors.white, 0.86)!,
              Color.lerp(accent, Colors.white, 0.94)!,
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _TopBar(
                title: group.title,
                accent: accent,
                count: tasks.length,
                listenTask: listenTask,
                wordTask: wordTask,
                onPlay: onPlay,
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  itemCount: tasks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                  itemBuilder: (context, index) {
                    final task = tasks[index];
                    return _VideoCard(
                      task: task,
                      accent: accent,
                      onTap: () => onPlay(task),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _accentOf(String kind) {
  switch (kind) {
    case 'expand':
      return const Color(0xFF22C3A3);
    case 'listen':
      return const Color(0xFF4A63D8);
    case 'speak':
      return const Color(0xFF5CB8EF);
    case 'word':
      return const Color(0xFF8A8077);
    default:
      return const Color(0xFF7DC242);
  }
}

/// 顶部：返回 + 分类名 + 集数 + 右侧圆入口（一键熏听 / 词汇练习）。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.accent,
    required this.count,
    required this.listenTask,
    required this.wordTask,
    required this.onPlay,
  });

  final String title;
  final Color accent;
  final int count;
  final PlanTask? listenTask;
  final PlanTask? wordTask;
  final Future<void> Function(PlanTask) onPlay;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 20, 0),
      child: Row(
        children: [
          TvFocus(
            borderRadius: 99,
            onTap: () => Navigator.of(context).maybePop(),
            semanticLabel: '返回',
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 18,
                color: Color(0xFF3D3A36),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            title,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              fontFamily: UkidsChildFont.bold,
              color: Color.lerp(accent, Colors.black, 0.35),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count 个${title.startsWith('熏听') || title.startsWith('词汇') ? '内容' : '视频'}',
            style: TextStyle(
              fontSize: 12.5,
              color: Color.lerp(
                accent,
                Colors.black,
                0.15,
              )?.withValues(alpha: 0.72),
            ),
          ),
          const Spacer(),
          if (listenTask != null) ...[
            _RoundEntry(
              icon: Icons.headphones_rounded,
              label: '一键熏听',
              accent: accent,
              onTap: () => onPlay(listenTask!),
            ),
            const SizedBox(width: 10),
          ],
          if (wordTask != null)
            _RoundEntry(
              icon: Icons.abc_rounded,
              label: '词汇练习',
              accent: accent,
              onTap: () => onPlay(wordTask!),
            ),
        ],
      ),
    );
  }
}

/// 带 3D 悬浮质感的视频卡（与 Today 同源，但为横向「封面在左」的窄条）。
///
/// 悬浮结构与 [TodayCard] 一致：
/// 1. 左上亮 → 右下略暗的轻微渐变
/// 2. 同色更深的「实体边」阴影（blur 小、offset 向下），像有厚度
/// 3. 一层很淡的落地柔影
/// 封面内缩 + 圆角 + BoxFit.cover 铺满。
class _VideoCard extends StatelessWidget {
  const _VideoCard({
    required this.task,
    required this.accent,
    required this.onTap,
  });

  final PlanTask task;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = _toneOf(task);
    final radius = BorderRadius.circular(UkidsChildRadius.card);
    final (ip, episode) = _linesOf(task);

    return SizedBox(
      height: 124,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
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
            BoxShadow(
              color: tone.shadow,
              blurRadius: 1.5,
              offset: const Offset(0, 7),
            ),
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
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Row(
                children: [
                  // 封面：内缩 + 圆角 + 铺满，与 Today 卡内嵌图区一致。
                  ClipRRect(
                    borderRadius: BorderRadius.circular(UkidsChildRadius.cover),
                    child: SizedBox(
                      width: 140,
                      height: double.infinity,
                      child: _Cover(task: task),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          ip,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: UkidsChildType.cardTitle,
                            fontWeight: FontWeight.w800,
                            fontFamily: UkidsChildFont.bold,
                            color: tone.fg,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          episode,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: UkidsChildType.cardSubtitle,
                            color: tone.subFg,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _CornerIcon(task: task, tone: tone),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面：铺满，失败/空回退占位。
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
          size: 30,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

/// 右下角播放角标：白圆 + 卡色三角（与 Today 卡一致）。
class _CornerIcon extends StatelessWidget {
  const _CornerIcon({required this.task, required this.tone});

  final PlanTask task;
  final _CardTone tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.play_arrow_rounded, size: 22, color: tone.bg),
    );
  }
}

/// 圆形入口（一键熏听 / 词汇练习），移到顶部工具条。
class _RoundEntry extends StatelessWidget {
  const _RoundEntry({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      semanticLabel: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(icon, size: 19, color: accent),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color.lerp(accent, Colors.black, 0.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片配色：按任务类型取整卡底色（与 Today 卡 [today_plan_mosaic] 同源）。
class _CardTone {
  const _CardTone(this.bg, this.fg, this.subFg);

  final Color bg;
  final Color fg;
  final Color subFg;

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

/// IP 名 / 剧集名。
(String, String) _linesOf(PlanTask task) {
  if (task.isWordTask) return ('词汇练习', '${task.wordCount} 个词');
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
  if (task.role == 'expand') return Icons.play_arrow_rounded;
  return Icons.graphic_eq_rounded;
}
