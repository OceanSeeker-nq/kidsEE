/// 分类列表页 —— 从今日页某张卡的**标题**点进来。
///
/// 对应原版：点「成长计划 ›」进入这一组的视频列表，右侧还有
/// 「一键熏听」「词汇练习」两个圆入口。
///
/// 交互约定：
/// - 点视频 → 从该条开始播，队列是整组，播完自动接下一集；
/// - 退出播放 → pop 回本页（播放页是压在本页之上的），
///   所以孩子看到的是"回到刚才的列表"，而不是被踢回 Today。
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';
import '../widgets.dart';
import '../widgets/today_plan_mosaic.dart';

class PlanGroupScreen extends StatelessWidget {
  const PlanGroupScreen({
    super.key,
    required this.group,
    required this.onPlay,
  });

  final PlanGroup group;

  /// 播某一条（队列由调用方按整组塞给播放器）。
  final Future<void> Function(PlanTask task) onPlay;

  @override
  Widget build(BuildContext context) {
    final tasks = group.tasks;
    final accent = _accentOf(group.kind);
    // 窄屏（<560dp）时右侧两个圆入口要收小，否则会把视频列表挤爆。
    final compact = MediaQuery.sizeOf(context).width < 560;
    final entrySize = compact ? 58.0 : 76.0;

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
              _TopBar(title: group.title, accent: accent, count: tasks.length),
              const SizedBox(height: 6),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        padding: const EdgeInsets.fromLTRB(20, 16, 12, 28),
                        itemCount: tasks.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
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
                    // 右侧圆入口：有对应内容才显示，没有就不硬凑。
                    if (listenTask != null) ...[
                      _RoundEntry(
                        icon: Icons.headphones_rounded,
                        label: '一键熏听',
                        accent: accent,
                        size: entrySize,
                        onTap: () => onPlay(listenTask!),
                      ),
                      SizedBox(width: compact ? 10 : 18),
                    ],
                    if (wordTask != null) ...[
                      _RoundEntry(
                        icon: Icons.abc_rounded,
                        label: '词汇练习',
                        accent: accent,
                        size: entrySize,
                        onTap: () => onPlay(wordTask!),
                      ),
                      SizedBox(width: compact ? 10 : 18),
                    ],
                    if (listenTask != null || wordTask != null)
                      Container(
                        width: 1,
                        height: 96,
                        margin: const EdgeInsets.only(right: 8),
                        color: Colors.black.withValues(alpha: 0.08),
                      ),
                  ],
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

/// 顶部：返回 + 分类名 + 集数。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.accent,
    required this.count,
  });

  final String title;
  final Color accent;
  final int count;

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
              color: Color.lerp(accent, Colors.black, 0.15)
                  ?.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }
}

/// 白底视频卡：封面 + 标题 + 播放角标。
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
    return SizedBox(
      width: 196,
      height: 168,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 110,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (task.coverUrl.isEmpty)
                      ColoredBox(color: Color.lerp(accent, Colors.white, 0.8)!)
                    else
                      Image.network(
                        task.coverUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            ColoredBox(color: Color.lerp(accent, Colors.white, 0.8)!),
                      ),
                    if (task.done)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: accent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        _episodeTitle(task),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF2E2B27),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Color.lerp(accent, Colors.white, 0.82),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 18,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 卡面只显示剧集名，IP 名已经在 Today 卡上出现过一次了。
  String _episodeTitle(PlanTask task) {
    final parts = task.title.split(' · ');
    return parts.length > 1 ? parts.sublist(1).join(' · ') : task.title;
  }
}

/// 右侧圆形入口（一键熏听 / 词汇练习）。
class _RoundEntry extends StatelessWidget {
  const _RoundEntry({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
    this.size = 76,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        width: size + 12,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.16),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                    spreadRadius: -4,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Icon(icon, size: size * 0.45, color: accent),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Color.lerp(accent, Colors.black, 0.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
