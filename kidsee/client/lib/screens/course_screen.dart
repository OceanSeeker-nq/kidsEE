import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models_media.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'player_screen.dart';

/// 课包详情：按步骤顺序解锁，完成一步才能进下一步。
class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key, required this.courseId});

  final String courseId;

  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  CourseDetail? _course;
  bool _loading = true;
  String? _error;
  bool _started = false;
  String? _busyStepId;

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
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _course == null;
      _error = null;
    });
    try {
      // 单机：本地 `courses.detail` 找不到课包时返回 null（后端是 404），
      // 这里转成 `{}` 让 `CourseDetail.fromJson` 走空状态分支，UI 不用改。
      final data = (await (await localApp(context)).courses.detail(widget.courseId, profile.id)) ??
          <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _course = CourseDetail.fromJson(data);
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

  Future<void> _startStep(CourseStep step) async {
    if (!step.unlocked || step.episodeId == null) return;
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;

    await openPlayer(
      context,
      profileId: profile.id,
      episodeId: step.episodeId!,
      mediaType: 'video',
      title: step.title,
    );

    if (!mounted) return;
    // 看完（打开播放器）即自动标记完成并推进解锁 ——
    // 之前 onComplete 从未被触发，进度永远不增长（死代码）。
    if (!step.done) {
      await _completeStep(step, silent: true);
    }
    await _load();
  }

  Future<void> _completeStep(CourseStep step, {bool silent = false}) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() => _busyStepId = step.id);
    try {
      final result = await (await localApp(context)).courses.completeStep(
        widget.courseId,
        step.stepNo,
        profile.id,
        score: 100,
      );
      if (!mounted) return;
      if (!silent) {
        showAppSnack(context, result['completed'] == true ? '整个课包完成啦！' : '第 ${step.stepNo} 步完成');
      } else if (result['completed'] == true) {
        showAppSnack(context, '整个课包完成啦！');
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyStepId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;
    final course = _course;

    final p = context.palette;
    return Scaffold(
      backgroundColor: p.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
        ),
        title: Text(course?.title ?? '课程', style: theme.textTheme.headlineSmall),
      ),
      body: _loading && course == null
          ? const LoadingView(message: '正在打开课程…')
          : _error != null && course == null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                    children: [
                      if (course != null) _Header(course: course),
                      const SizedBox(height: 18),
                      if (course == null || course.steps.isEmpty)
                        const EmptyState(
                          title: '这个课程还没有步骤',
                          message: '家长可以在内容管理里给课程添加剧集。',
                          icon: Icons.menu_book_outlined,
                        )
                      else
                        for (final step in course.steps)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _StepTile(
                              step: step,
                              busy: _busyStepId == step.id,
                              onStart: () => _startStep(step),
                            ),
                          ),
                    ],
                  ),
                ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: p.isDark
                        ? [const Color(0xFF2E2A44), p.brandSubtle]
                        : [AppColors.softLilac, context.palette.brandSubtle],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.menu_book_rounded,
                  color: p.categoryPurple,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(course.title, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 3),
                    Text(
                      course.isSequential ? '按顺序解锁' : '自由学习',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (course.description.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(course.description, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 14),
          AppProgressBar(value: course.progress.percent / 100, height: 8),
          const SizedBox(height: 6),
          Text(
            '已完成 ${course.progress.completedSteps}/${course.progress.totalSteps} 步',
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.step,
    required this.busy,
    required this.onStart,
  });

  final CourseStep step;
  final bool busy;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final locked = !step.unlocked;
    final color = step.done
        ? p.brandPrimary
        : locked
            ? p.textSecondary
            : p.categoryPurple;

    return Opacity(
      opacity: locked ? 0.55 : 1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: step.done
                ? p.success.withValues(alpha: 0.6)
                : p.borderDefault.withValues(alpha: p.isDark ? 1 : 0.85),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: step.done
                  ? Icon(Icons.check_rounded, size: 20, color: color)
                  : locked
                      ? Icon(Icons.lock_outline_rounded, size: 18, color: color)
                      : Text(
                          '${step.stepNo}',
                          style: TextStyle(fontWeight: FontWeight.w900, color: color),
                        ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    step.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    step.episodeTitle ?? step.statusLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Pill(
              label: step.statusLabel,
              color: color,
              compact: true,
            ),
            if (!locked && !step.done) ...[
              const SizedBox(width: 6),
              TvFocus(
                borderRadius: 12,
                onTap: busy ? null : onStart,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: busy
                      ? const Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
