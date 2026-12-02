import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 家长端：主题合集管理（列表 + 新建/编辑 + 增删条目）。
class ParentCollectionsScreen extends StatefulWidget {
  const ParentCollectionsScreen({super.key, this.embedded = false, this.active = true});

  final bool embedded;
  final bool active;

  @override
  State<ParentCollectionsScreen> createState() => _ParentCollectionsScreenState();
}

class _ParentCollectionsScreenState extends State<ParentCollectionsScreen> {
  List<CollectionSummary> _items = [];
  bool _loading = true;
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

  @override
  void didUpdateWidget(covariant ParentCollectionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    final local = await localApp(context);
    if (!silent) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
      });
    }
    try {
      final data = <String, dynamic>{
        'items': await local.collections.list(includeArchived: true),
      };
      if (!mounted) return;
      setState(() {
        _items = (data['items'] as List? ?? [])
            .map((e) => CollectionSummary.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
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

  Future<void> _edit([CollectionSummary? collection]) async {
    await showAppDialog<void>(
      context: context,
      builder: (_) => _CollectionEditDialog(collection: collection),
    );
    if (mounted) _load(silent: true);
  }

  Future<void> _manage(CollectionSummary collection) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _CollectionItemsScreen(collection: collection),
      ),
    );
    if (mounted) _load(silent: true);
  }

  Future<void> _archive(CollectionSummary c) async {
    final ok = await showConfirmDialog(
      context,
      title: '归档「${c.title}」？',
      message: '归档后孩子端看不到这个主题，里面的条目会保留。',
      confirmLabel: '归档',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      await (await localApp(context)).collections.archive(c.id);
      if (!mounted) return;
      showAppSnack(context, '已归档');
      _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);

    return ListView(
      padding: EdgeInsets.fromLTRB(r.pagePadding, 20, r.pagePadding, 36),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('主题合集', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 4),
                  Text(
                    '把内容按场景或兴趣打包，孩子会在探索页看到「主题」货架。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add_rounded, size: 19),
              label: const Text('新建主题'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const SoftCard(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 50),
              child: LoadingView(message: '正在读取主题…'),
            ),
          )
        else if (_error != null)
          SoftCard(child: ErrorView(message: _error!, onRetry: _load))
        else if (_items.isEmpty)
          SoftCard(
            child: EmptyState(
              title: '还没有主题',
              message: '点右上角「新建主题」，比如「睡前故事」「学颜色」。',
              icon: Icons.collections_bookmark_outlined,
              action: FilledButton(onPressed: () => _edit(), child: const Text('新建主题')),
            ),
          )
        else
          for (final c in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SoftCard(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        // 浅紫 → 品牌浅底的封面渐变：深色下换成深紫，
                        // 深底上的浅粉紫块会完全脱离层级。
                        gradient: LinearGradient(
                          colors: [
                            context.palette.isDark
                                ? const Color(0xFF2E2A44)
                                : AppColors.softLilac,
                            context.palette.brandSubtle,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: c.icon.isNotEmpty
                          ? Text(c.icon, style: TextStyle(fontSize: 20))
                          : Icon(Icons.auto_stories_rounded,
                              color: context.palette.categoryPurple, size: 20),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(c.title, style: theme.textTheme.titleSmall),
                              SizedBox(width: 8),
                              Pill(label: '${c.itemCount} 个', compact: true),
                              if (c.status != 'active') ...[
                                SizedBox(width: 6),
                                Pill(label: '已归档', color: context.palette.textSecondary, compact: true),
                              ],
                            ],
                          ),
                          if (c.subtitle.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(c.subtitle, style: theme.textTheme.labelSmall),
                          ],
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _manage(c),
                      child: const Text('管理内容'),
                    ),
                    IconButton(
                      tooltip: '编辑',
                      onPressed: () => _edit(c),
                      icon: Icon(Icons.edit_outlined, size: 19),
                    ),
                    IconButton(
                      tooltip: '归档',
                      onPressed: () => _archive(c),
                      icon: Icon(Icons.archive_outlined, size: 19, color: context.palette.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// 合集里的条目管理。
class _CollectionItemsScreen extends StatefulWidget {
  const _CollectionItemsScreen({required this.collection});
  final CollectionSummary collection;

  @override
  State<_CollectionItemsScreen> createState() => _CollectionItemsScreenState();
}

class _CollectionItemsScreenState extends State<_CollectionItemsScreen> {
  CollectionDetail? _detail;
  List<ContentItem> _available = [];
  bool _loading = true;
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

  Future<void> _load() async {
    final state = AppScope.read(context);
    final local = await localApp(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    if (!mounted) return;
    setState(() {
      _loading = _detail == null;
      _error = null;
    });
    try {
      final results = await Future.wait<Map<String, dynamic>>([
        local.collections.list(includeArchived: true).then(
              (items) => <String, dynamic>{'items': items},
            ),
        local.contentList(profileId: profile.id, limit: 100),
      ]);
      // 管理端详情：用孩子视角读一次拿条目（条目展示不需要家长专属字段）
      final Map<String, dynamic>? detailData = (await local.collections.detail(
            widget.collection.id,
            profile: <String, Object?>{'id': profile.id},
          ))
          ?.cast<String, dynamic>();
      if (!mounted) return;
      setState(() {
        _detail = CollectionDetail.fromJson(detailData ?? <String, dynamic>{});
        _available = (results[1]['items'] as List? ?? [])
            .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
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

  Future<void> _addItem() async {
    final existing = (_detail?.items ?? []).map((e) => e.contentId).toSet();
    final candidates = _available.where((c) => !existing.contains(c.id)).toList();
    if (candidates.isEmpty) {
      showAppSnack(context, '没有可添加的内容了');
      return;
    }
    final picked = await showAppDialog<ContentItem>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加到主题'),
        content: SizedBox(
          width: 420,
          height: 400,
          child: ListView.builder(
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final c = candidates[index];
              return ListTile(
                dense: true,
                leading: Icon(mediaIcon(c.type), color: context.palette.brandPrimary),
                title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${c.levelCode} · ${c.episodeCount} 集'),
                onTap: () => Navigator.of(context).pop(c),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    try {
      await (await localApp(context)).collections.addItem(
            widget.collection.id,
            contentId: picked.id,
          );
      if (!mounted) return;
      showAppSnack(context, '已添加「${picked.title}」');
      _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _remove(CollectionItem item) async {
    try {
      await (await localApp(context)).collections.removeItem(
            widget.collection.id,
            item.itemId,
          );
      if (!mounted) return;
      showAppSnack(context, '已移出主题');
      _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _move(int index, int delta) async {
    final items = _detail?.items;
    if (items == null) return;
    final target = index + delta;
    if (target < 0 || target >= items.length) return;
    final ids = items.map((e) => e.itemId).toList();
    final moved = ids.removeAt(index);
    ids.insert(target, moved);
    try {
      await (await localApp(context)).collections.reorder(widget.collection.id, ids);
      await _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: context.palette.surfaceSecondary,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: context.palette.textPrimary),
        ),
        title: Text(widget.collection.title, style: theme.textTheme.headlineSmall),
        actions: [
          TextButton.icon(
            onPressed: _addItem,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加内容'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading && _detail == null
          ? const LoadingView(message: '正在读取主题内容…')
          : _error != null && _detail == null
              ? ErrorView(message: _error!, onRetry: _load)
              : _detail == null || _detail!.items.isEmpty
                  ? EmptyState(
                      title: '这个主题还没有内容',
                      message: '点右上角「添加内容」挑几个放进来。',
                      icon: Icons.playlist_add_rounded,
                      action: FilledButton(
                        onPressed: _addItem,
                        child: const Text('添加内容'),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
                      itemCount: _detail!.items.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = _detail!.items[index];
                        return SoftCard(
                          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 26,
                                child: Text(
                                  '${index + 1}',
                                  style: theme.textTheme.labelMedium,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              const SizedBox(width: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                  width: 60,
                                  height: 44,
                                  child: NetworkCover(
                                    url: item.coverUrl,
                                    radius: 10,
                                    icon: mediaIcon(item.mediaType),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.levelCode.isEmpty ? item.category : item.levelCode,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '上移',
                                onPressed: index == 0 ? null : () => _move(index, -1),
                                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                              ),
                              IconButton(
                                tooltip: '下移',
                                onPressed: index == _detail!.items.length - 1
                                    ? null
                                    : () => _move(index, 1),
                                icon: Icon(Icons.arrow_downward_rounded, size: 18),
                              ),
                              IconButton(
                                tooltip: '移出',
                                onPressed: () => _remove(item),
                                icon: Icon(Icons.close_rounded,
                                    size: 18, color: context.palette.error),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}

/// 新建 / 编辑主题弹窗。
class _CollectionEditDialog extends StatefulWidget {
  const _CollectionEditDialog({this.collection});
  final CollectionSummary? collection;

  @override
  State<_CollectionEditDialog> createState() => _CollectionEditDialogState();
}

class _CollectionEditDialogState extends State<_CollectionEditDialog> {
  final _title = TextEditingController();
  final _subtitle = TextEditingController();
  final _description = TextEditingController();
  final _icon = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.collection;
    if (c != null) {
      _title.text = c.title;
      _subtitle.text = c.subtitle;
      _description.text = c.description;
      _icon.text = c.icon;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    _description.dispose();
    _icon.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = '主题名称不能为空');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = {
      'title': _title.text.trim(),
      'subtitle': _subtitle.text.trim(),
      'description': _description.text.trim(),
      'icon': _icon.text.trim(),
    };
    try {
      final local = await localApp(context);
      if (widget.collection == null) {
        await local.collections.create(body);
      } else {
        await local.collections.update(widget.collection!.id, body);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.collection == null ? '新建主题' : '编辑主题'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '主题名称', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _subtitle,
              decoration: const InputDecoration(
                labelText: '一句话说明（选填）',
                hintText: '安静下来，准备睡觉',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '详细描述（选填）',
                isDense: true,
              ),
            ),
            SizedBox(height: 12),
            TextField(
              controller: _icon,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: '图标 emoji（选填）',
                hintText: '🌙',
                isDense: true,
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: context.palette.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? '保存中…' : '保存'),
        ),
      ],
    );
  }
}
