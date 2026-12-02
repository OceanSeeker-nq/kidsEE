import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 家长端课包管理（阶段 2 · B3）。
///
/// 课包 = 一条内容下按顺序解锁的「步骤 → 节目」编排。
/// 家长在这里：
///   - 看到该内容下的所有课包（含归档）
///   - 新建课包（顺序解锁 / 自由解锁）
///   - 编辑标题与说明、切换解锁方式
///   - 增删步骤、调整步骤顺序、设置每步的节目和及格分
///
/// 所有写操作走 `/api/admin/courses*`，需要家长验证。
class ParentCourseManageScreen extends StatefulWidget {
  const ParentCourseManageScreen({
    super.key,
    required this.contentId,
    required this.contentTitle,
    this.episodes = const [],
  });

  final String contentId;
  final String contentTitle;

  /// 内容下的节目列表，为步骤挑选节目用。为空时退化为手填节目 ID。
  final List<Map<String, dynamic>> episodes;

  @override
  State<ParentCourseManageScreen> createState() => _ParentCourseManageScreenState();
}

class _ParentCourseManageScreenState extends State<ParentCourseManageScreen> {
  List<Map<String, dynamic>> _courses = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      // 单机：本地课包表（含归档）。
      final items = await (await LocalApp.instance())
          .courses
          .listForContent(widget.contentId);
      if (!mounted) return;
      setState(() {
        _courses = items.map((e) => Map<String, dynamic>.from(e)).toList();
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

  /// 新建课包：标题 + 说明 + 解锁方式。
  Future<void> _createCourse() async {
    final result = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CourseFormDialog(
        title: '新建课包',
        initialTitle: widget.contentTitle,
        initialUnlockMode: 'sequential',
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance()).courses.createCourse(widget.contentId, result);
      if (!mounted) return;
      showAppSnack(context, '课包已创建');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCourse(Map<String, dynamic> course) async {
    final result = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CourseFormDialog(
        title: '编辑课包',
        initialTitle: asString(course['title']),
        initialDescription: asString(course['description']),
        initialUnlockMode: asString(course['unlockMode'], 'sequential'),
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance())
          .courses
          .updateCourse(asString(course['id']), result);
      if (!mounted) return;
      showAppSnack(context, '课包已保存');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _archiveCourse(Map<String, dynamic> course) async {
    final ok = await showConfirmDialog(
      context,
      title: '归档课包',
      message: '归档后孩子端不再显示「${asString(course['title'])}」，已完成的进度保留。',
      confirmLabel: '归档',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance()).courses.archiveCourse(asString(course['id']));
      if (!mounted) return;
      showAppSnack(context, '课包已归档');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addStep(Map<String, dynamic> course) async {
    final courseId = asString(course['id']);
    final steps = (course['steps'] as List? ?? []);
    final nextNo = steps.isEmpty
        ? 1
        : (steps
                .map((s) => asInt((s as Map)['stepNo']))
                .fold<int>(0, (a, b) => a > b ? a : b)) +
            1;
    final result = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _StepFormDialog(
        title: '添加第 $nextNo 步',
        nextNo: nextNo,
        episodes: widget.episodes,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance()).courses.addStep(courseId, result);
      if (!mounted) return;
      showAppSnack(context, '已添加第 $nextNo 步');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editStep(Map<String, dynamic> step) async {
    final result = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _StepFormDialog(
        title: '编辑第 ${asInt(step['stepNo'])} 步',
        nextNo: asInt(step['stepNo']),
        episodes: widget.episodes,
        initial: step,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance())
          .courses
          .updateStep(asString(step['id']), result);
      if (!mounted) return;
      showAppSnack(context, '步骤已保存');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteStep(Map<String, dynamic> step) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除步骤',
      message: '删除后这一步的节目不再属于课包，孩子已完成的记录会保留。',
      confirmLabel: '删除',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance()).courses.deleteStep(asString(step['id']));
      if (!mounted) return;
      showAppSnack(context, '步骤已删除');
      await _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 原为 `width >= 760 ? 26 : 12`，改由统一自适应体系给出，避免 760 这个孤立阈值。
    final pad = Responsive.of(context).pagePadding;

    return Scaffold(
      body: PageFrame(
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, 10, pad, 30),
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '课包管理',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineMedium,
                        ),
                        Text(
                          widget.contentTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createCourse,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('新建课包'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                SoftCard(child: ErrorView(message: _error!, onRetry: _load)),
                const SizedBox(height: 14),
              ],
              if (_loading)
                const SoftCard(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: LoadingView(message: '正在读取课包…'),
                  ),
                )
              else if (_courses.isEmpty)
                SoftCard(
                  child: EmptyState(
                    title: '还没有课包',
                    message: '课包把一集集节目编排成「先看这集，再跟读，再看下一集」的学习路径。',
                    icon: Icons.school_outlined,
                    action: FilledButton.icon(
                      onPressed: _busy ? null : _createCourse,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('新建第一个课包'),
                    ),
                  ),
                )
              else
                for (final course in _courses)
                  _CourseCard(
                    course: course,
                    busy: _busy,
                    onEdit: () => _editCourse(course),
                    onArchive: () => _archiveCourse(course),
                    onAddStep: () => _addStep(course),
                    onEditStep: _editStep,
                    onDeleteStep: _deleteStep,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    required this.course,
    required this.busy,
    required this.onEdit,
    required this.onArchive,
    required this.onAddStep,
    required this.onEditStep,
    required this.onDeleteStep,
  });

  final Map<String, dynamic> course;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onArchive;
  final VoidCallback onAddStep;
  final void Function(Map<String, dynamic> step) onEditStep;
  final void Function(Map<String, dynamic> step) onDeleteStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = (course['steps'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList()
      ..sort((a, b) => asInt(a['stepNo']).compareTo(asInt(b['stepNo'])));
    final archived = asBool(course['archived']) || asString(course['status']) == 'archived';
    final sequential = asString(course['unlockMode'], 'sequential') == 'sequential';

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SoftCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.palette.categoryPurple.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(Icons.school_rounded, color: context.palette.categoryPurple, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              asString(course['title'], '未命名课包'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          SizedBox(width: 8),
                          Pill(
                            label: archived ? '已归档' : '进行中',
                            color: archived ? context.palette.textSecondary : context.palette.brandPrimary,
                            compact: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          sequential ? '顺序解锁' : '自由解锁',
                          '${steps.length} 步',
                          if (asString(course['description']).isNotEmpty)
                            asString(course['description']),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '课包操作',
                  enabled: !busy,
                  onSelected: (value) {
                    if (value == 'edit') onEdit();
                    if (value == 'archive' && !archived) onArchive();
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(value: 'edit', child: Text('编辑课包')),
                    if (!archived)
                      PopupMenuItem(value: 'archive', child: Text('归档课包')),
                  ],
                ),
              ],
            ),
            SizedBox(height: 12),
            if (steps.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.palette.surfaceSecondary,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.palette.borderDefault),
                ),
                child: Text('还没有步骤', style: theme.textTheme.labelSmall),
              )
            else
              for (final step in steps)
                _StepRow(
                  step: step,
                  busy: busy,
                  onEdit: () => onEditStep(step),
                  onDelete: () => onDeleteStep(step),
                ),
            if (!archived) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : onAddStep,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('添加步骤'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> step;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.palette.surfaceSecondary,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.palette.borderDefault),
        ),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: context.palette.borderDefault),
              ),
              child: Text(
                '${asInt(step['stepNo'])}',
                style: theme.textTheme.labelLarge?.copyWith(color: context.palette.textPrimary),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    asString(step['title'], '未命名步骤'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    [
                      if (asString(step['episodeTitle']).isNotEmpty)
                        asString(step['episodeTitle'])
                      else if (asString(step['episodeId']).isNotEmpty)
                        '节目 ${asString(step['episodeId'])}'
                      else
                        '未绑定节目',
                      '及格 ${asInt(step['passScore'], 60)} 分',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '步骤操作',
              enabled: !busy,
              onSelected: (value) {
                if (value == 'edit') onEdit();
                if (value == 'delete') onDelete();
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'edit', child: Text('编辑步骤')),
                PopupMenuItem(value: 'delete', child: Text('删除步骤')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Dialogs                                                                    */
/* -------------------------------------------------------------------------- */

class _CourseFormDialog extends StatefulWidget {
  const _CourseFormDialog({
    required this.title,
    required this.initialTitle,
    required this.initialUnlockMode,
    this.initialDescription = '',
  });

  final String title;
  final String initialTitle;
  final String initialDescription;
  final String initialUnlockMode;

  @override
  State<_CourseFormDialog> createState() => _CourseFormDialogState();
}

class _CourseFormDialogState extends State<_CourseFormDialog> {
  late final TextEditingController _title =
      TextEditingController(text: widget.initialTitle);
  late final TextEditingController _description =
      TextEditingController(text: widget.initialDescription);
  late String _unlockMode = widget.initialUnlockMode;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(
                labelText: '课包名称',
                hintText: '例如：形状启蒙',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '说明（可选）',
                hintText: '写给家长自己看的备注',
              ),
            ),
            const SizedBox(height: 14),
            const Text('解锁方式', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'sequential', label: Text('顺序解锁')),
                ButtonSegment(value: 'free', label: Text('自由解锁')),
              ],
              selected: {_unlockMode},
              onSelectionChanged: (v) => setState(() => _unlockMode = v.first),
            ),
            const SizedBox(height: 6),
            Text(
              _unlockMode == 'sequential'
                  ? '完成上一步才能进入下一步。'
                  : '孩子可以任选一步开始。',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) {
              showAppSnack(context, '请填写课包名称', error: true);
              return;
            }
            Navigator.pop(context, {
              'title': title,
              'description': _description.text.trim(),
              'unlockMode': _unlockMode,
            });
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _StepFormDialog extends StatefulWidget {
  const _StepFormDialog({
    required this.title,
    required this.nextNo,
    required this.episodes,
    this.initial,
  });

  final String title;
  final int nextNo;
  final List<Map<String, dynamic>> episodes;
  final Map<String, dynamic>? initial;

  @override
  State<_StepFormDialog> createState() => _StepFormDialogState();
}

class _StepFormDialogState extends State<_StepFormDialog> {
  late final TextEditingController _title =
      TextEditingController(text: asString(widget.initial?['title']));
  late final TextEditingController _passScore =
      TextEditingController(text: '${asInt(widget.initial?['passScore'], 60)}');
  late final TextEditingController _episodeId =
      TextEditingController(text: asString(widget.initial?['episodeId']));
  String? _pickedEpisodeId;

  @override
  void initState() {
    super.initState();
    final initialId = asString(widget.initial?['episodeId']);
    if (initialId.isNotEmpty) _pickedEpisodeId = initialId;
  }

  @override
  void dispose() {
    _title.dispose();
    _passScore.dispose();
    _episodeId.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasEpisodes = widget.episodes.isNotEmpty;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(
                labelText: '步骤名称',
                hintText: '例如：看第 1 集',
              ),
            ),
            const SizedBox(height: 12),
            if (hasEpisodes) ...[
              const Text('绑定节目', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _pickedEpisodeId,
                isExpanded: true,
                decoration: const InputDecoration(border: OutlineInputBorder()),
                hint: const Text('选择一个节目'),
                items: [
                  for (final ep in widget.episodes)
                    DropdownMenuItem(
                      value: asString(ep['id']),
                      child: Text(
                        '第 ${asInt(ep['episodeNo'])} 集 · ${asString(ep['title'])}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _pickedEpisodeId = v),
              ),
            ] else ...[
              TextField(
                controller: _episodeId,
                decoration: const InputDecoration(
                  labelText: '节目 ID',
                  hintText: '内容下还没有节目时手工填写',
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '提示：先在这条内容下上传节目，就能在下拉框里选了。',
                style: theme.textTheme.labelSmall,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _passScore,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '及格分',
                hintText: '60',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final episodeId = hasEpisodes
                ? (_pickedEpisodeId ?? '')
                : _episodeId.text.trim();
            if (episodeId.isEmpty) {
              showAppSnack(context, '请选择这一步要绑定的节目', error: true);
              return;
            }
            Navigator.pop(context, {
              'stepNo': widget.nextNo,
              if (_title.text.trim().isNotEmpty) 'title': _title.text.trim(),
              'episodeId': episodeId,
              'passScore': int.tryParse(_passScore.text.trim()) ?? 60,
            });
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
