import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/* -------------------------------------------------------------------------- */
/* Playlist library                                                           */
/* -------------------------------------------------------------------------- */

class ParentPlaylistScreen extends StatefulWidget {
  const ParentPlaylistScreen({
    super.key,
    this.embedded = false,
    this.active = true,
  });

  final bool embedded;
  final bool active;

  @override
  State<ParentPlaylistScreen> createState() => _ParentPlaylistScreenState();
}

class _ParentPlaylistScreenState extends State<ParentPlaylistScreen> {
  List<PlaylistSummary> _playlists = [];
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
  void didUpdateWidget(covariant ParentPlaylistScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
  }

  Future<void> _load() async {
    final local = await localApp(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = <String, dynamic>{
        'items': await local.playlists.list(parent: true),
      };
      if (!mounted) return;
      setState(() {
        _playlists = (data['items'] as List? ?? [])
            .map(
              (e) =>
                  PlaylistSummary.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _create() async {
    final created = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _PlaylistMetaDialog(),
    );
    if (created == null || !mounted) return;
    try {
      await (await localApp(context)).playlists.create(created);
      await _load();
      if (mounted) showAppSnack(context, '播单已创建');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _open(PlaylistSummary playlist) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PlaylistEditScreen(playlist: playlist)),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final content = ListView(
      padding: EdgeInsets.fromLTRB(
        widget.embedded ? r.pagePadding : 18,
        widget.embedded ? 24 : 12,
        widget.embedded ? r.pagePadding : 18,
        36,
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.embedded) ...[
              IconButton(
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('家庭播单', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 4),
                  Text(
                    '把节目按固定顺序排好，孩子可以从首页直接连续播放。单个播单最多 500 集。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            AsyncActionButton(
              label: '新建播单',
              icon: Icons.add_rounded,
              onPressed: _create,
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: '刷新',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const SoftCard(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 70),
              child: LoadingView(message: '正在读取播单…'),
            ),
          )
        else if (_error != null)
          SoftCard(
            child: ErrorView(message: _error!, onRetry: _load),
          )
        else if (_playlists.isEmpty)
          SoftCard(
            child: EmptyState(
              title: '还没有家庭播单',
              message: '把同一主题的节目放进播单，孩子就能按顺序连续观看或收听。',
              icon: Icons.queue_music_rounded,
              action: FilledButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add_rounded),
                label: const Text('新建播单'),
              ),
            ),
          )
        else ...[
          if (r.useTwoPane)
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final playlist in _playlists)
                  SizedBox(
                    width: (r.width - 100) / 2,
                    child: _playlistCard(playlist),
                  ),
              ],
            )
          else
            for (final playlist in _playlists) ...[
              _playlistCard(playlist),
              SizedBox(height: 12),
            ],
          SizedBox(height: 4),
          SoftCard(
            color: context.palette.brandSubtle,
            border: Border.all(color: context.palette.success.withValues(alpha: 0.35)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  color: context.palette.brandPrimary,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '锁定的播单只在家长验证后可见，孩子端不会显示，也不能通过首页入口进入。可以在家庭设置里为孩子指定“首页固定播放列表”。',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (widget.embedded) return PageFrame(padded: false, child: content);
    return Scaffold(body: PageFrame(child: content));
  }

  Widget _playlistCard(PlaylistSummary playlist) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(playlist),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                height: 72,
                child: NetworkCover(
                  url: playlist.coverUrl,
                  radius: 14,
                  icon: Icons.queue_music_rounded,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            playlist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        if (playlist.locked)
                          Pill(label: '家长锁定', color: context.palette.error),
                      ],
                    ),
                    if (playlist.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        playlist.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    SizedBox(height: 8),
                    Text(
                      '${playlist.itemCount} 集 · ${durationLabel(playlist.totalDurationSec)}'
                      '${playlist.updatedAt.isEmpty ? '' : ' · 更新于 ${shortDate(playlist.updatedAt.split('T').first)}'}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: context.palette.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Playlist editor                                                            */
/* -------------------------------------------------------------------------- */

class PlaylistEditScreen extends StatefulWidget {
  const PlaylistEditScreen({super.key, required this.playlist});

  final PlaylistSummary playlist;

  @override
  State<PlaylistEditScreen> createState() => _PlaylistEditScreenState();
}

class _PlaylistEditScreenState extends State<PlaylistEditScreen> {
  late PlaylistSummary _summary;
  List<Episode> _items = [];
  bool _loading = true;
  bool _saving = false;
  bool _deleting = false;
  bool _adding = false;
  String? _error;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _summary = widget.playlist;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final local = await localApp(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 本地 detail 直接返回摘要 + items（没有 `playlist` 外层包装）。
      final data = await local.playlists.detail(_summary.id);
      if (!mounted) return;
      final detail = PlaylistDetail.fromJson(
        Map<String, dynamic>.from(data as Map? ?? {}),
      );
      setState(() {
        _summary = detail.summary;
        _items = detail.items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _editMeta() async {
    final result = await showAppDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _PlaylistMetaDialog(playlist: _summary),
    );
    if (result == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await (await localApp(context)).playlists.update(_summary.id, result);
      await _load();
      if (mounted) showAppSnack(context, '播单信息已保存');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleLock() async {
    setState(() => _saving = true);
    try {
      await (await localApp(context)).playlists.update(
        _summary.id,
        {'locked': !_summary.locked},
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showConfirmDialog(
      context,
      title: '删除「${_summary.name}」？',
      message: '播单会永久删除，里面的节目和播放记录不受影响。',
      confirmLabel: '删除',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      await (await localApp(context)).playlists.delete(_summary.id);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _deleting = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _removeItem(Episode episode) async {
    try {
      await (await localApp(context)).playlists.removeItem(
        _summary.id,
        episode.id,
      );
      await _load();
      if (mounted) showAppSnack(context, '已从播单移除');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _move(int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= _items.length) return;
    final previous = List<Episode>.from(_items);
    setState(() {
      final item = _items.removeAt(index);
      _items.insert(target, item);
    });
    try {
      final ids = _items.map((e) => e.id).toList();
      final local = await localApp(context);
      await local.playlists.reorder(_summary.id, ids);
      if (!mounted) return;
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _items = previous);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _addItems() async {
    if (_adding) return;
    final local = await localApp(context);
    if (!mounted) return;
    setState(() => _adding = true);
    try {
      // 本地 contentList 只返回 status = 'active' 的内容，与管理端
      // 「只要在架的」的口径一致。
      final data = await local.contentList(limit: 200);
      if (!mounted) return;
      final contents = (data['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => asString(e['status'], 'active') == 'active')
          .toList();
      if (contents.isEmpty) {
        setState(() => _adding = false);
        showAppSnack(context, '没有可添加的内容');
        return;
      }
      final content = await showAppSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        fallbackTitle: '选择内容',
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text(
                    '选择内容',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text('下一步可以选择其中一集，或一次加入全部节目。'),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: contents.length,
                    itemBuilder: (context, index) {
                      final item = contents[index];
                      return ListTile(
                        leading: SizedBox(
                          width: 58,
                          height: 42,
                          child: NetworkCover(
                            url: asString(item['coverUrl']),
                            radius: 9,
                            icon: mediaIcon(asString(item['type'], 'video')),
                          ),
                        ),
                        title: Text(asString(item['title'])),
                        subtitle: Text(
                          '${asString(item['levelCode'], 'P1')} · ${asString(item['type']) == 'audio' ? '音频' : '视频'} · ${asInt(item['episodeCount'])} 集',
                        ),
                        onTap: () => Navigator.pop(context, item),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || content == null) {
        if (mounted) setState(() => _adding = false);
        return;
      }
      final detail = Map<String, dynamic>.from(
        await local.contentDetail(asString(content['id'])) ??
            const <String, Object?> {},
      );
      final episodes = (detail['episodes'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => asString(e['status'], 'active') == 'active')
          .toList();
      if (episodes.isEmpty) {
        setState(() => _adding = false);
        showAppSnack(context, '这个内容还没有可添加的节目', error: true);
        return;
      }
      final selection = await showAppSheet<_EpisodeSelection>(
        context: context,
        isScrollControlled: true,
        fallbackTitle: '选择节目',
        builder: (context) => _EpisodePickerSheet(
          contentTitle: asString(content['title']),
          mediaType: asString(content['type'], 'video'),
          episodes: episodes,
        ),
      );
      if (!mounted || selection == null) {
        if (mounted) setState(() => _adding = false);
        return;
      }
      final ids = selection.all
          ? episodes.map((e) => asString(e['id'])).toList()
          : selection.episodeIds;
      var added = 0;
      for (final id in ids) {
        final result = await local.playlists.addItems(_summary.id, episodeId: id);
        added += asInt(result['added']);
      }
      if (!mounted) return;
      setState(() => _adding = false);
      await _load();
      if (mounted)
        showAppSnack(context, added > 0 ? '已加入 $added 集' : '所选节目已在播单里');
    } catch (error) {
      if (!mounted) return;
      setState(() => _adding = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    // 播单详情页右栏是逐集列表（每行带封面缩略图），左栏是封面 + 元信息卡。
    // 840–1199 时两栏各分到 ~400dp，缩略图 + 标题 + 两个排序按钮会挤，
    // 所以这个页面比别的要求更宽：到 large（1200dp）才开双栏。
    final wide = r.atLeast(WindowSize.large);

    final headerCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 112,
                height: 82,
                child: NetworkCover(
                  url: _summary.coverUrl,
                  radius: 16,
                  icon: Icons.queue_music_rounded,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _summary.name,
                            style: theme.textTheme.headlineMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(width: 8),
                        if (_summary.locked)
                          Pill(label: '家长锁定', color: context.palette.error),
                      ],
                    ),
                    if (_summary.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        _summary.description,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      '${_summary.itemCount} 集 · ${durationLabel(_summary.totalDurationSec)}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _adding ? null : _addItems,
                icon: const Icon(Icons.playlist_add_rounded, size: 18),
                label: Text(_adding ? '添加中…' : '添加节目'),
              ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _editMeta,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('编辑信息'),
              ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _toggleLock,
                icon: Icon(
                  _summary.locked
                      ? Icons.lock_open_rounded
                      : Icons.lock_outline_rounded,
                  size: 18,
                ),
                label: Text(_summary.locked ? '解除家长锁' : '设为家长锁定'),
              ),
              OutlinedButton.icon(
                onPressed: _deleting ? null : _delete,
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.palette.error,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(_deleting ? '删除中…' : '删除播单'),
              ),
            ],
          ),
        ],
      ),
    );

    final itemsCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '节目顺序',
            subtitle: '孩子会从上到下连续播放',
            icon: Icons.format_list_numbered_rounded,
          ),
          const SizedBox(height: 10),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (!_loading && _items.isEmpty)
            EmptyState(
              title: '播单还是空的',
              message: '添加节目后，可以把播单设为孩子首页的固定入口。',
              icon: Icons.playlist_add_rounded,
              action: FilledButton.icon(
                onPressed: _adding ? null : _addItems,
                icon: const Icon(Icons.add_rounded),
                label: const Text('添加节目'),
              ),
            )
          else
            for (var i = 0; i < _items.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 7, 2, 7),
                  decoration: BoxDecoration(
                    color: context.palette.surfaceSecondary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: Text(
                          '${i + 1}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: context.palette.textSecondary,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 62,
                        height: 44,
                        child: NetworkCover(
                          url: _items[i].coverUrl,
                          radius: 9,
                          icon: mediaIcon(_items[i].mediaType),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _items[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              '${_items[i].contentTitle.isEmpty ? '' : '${_items[i].contentTitle} · '}${durationLabel(_items[i].durationSec)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '上移',
                        visualDensity: VisualDensity.compact,
                        onPressed: i == 0 ? null : () => _move(i, -1),
                        icon: const Icon(
                          Icons.keyboard_arrow_up_rounded,
                          size: 20,
                        ),
                      ),
                      IconButton(
                        tooltip: '下移',
                        visualDensity: VisualDensity.compact,
                        onPressed: i == _items.length - 1
                            ? null
                            : () => _move(i, 1),
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                        ),
                      ),
                      IconButton(
                        tooltip: '移出播单',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _removeItem(_items[i]),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: context.palette.error,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );

    final body = ListView(
      padding: EdgeInsets.fromLTRB(
        r.pagePadding,
        10,
        r.pagePadding,
        30,
      ),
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
              child: Text(
                '播单详情',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: '刷新',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_error != null) ...[
          SoftCard(
            child: ErrorView(message: _error!, onRetry: _load),
          ),
          const SizedBox(height: 12),
        ],
        if (!wide) ...[
          headerCard,
          const SizedBox(height: 14),
          itemsCard,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: headerCard),
              const SizedBox(width: 16),
              Expanded(flex: 7, child: itemsCard),
            ],
          ),
      ],
    );

    return Scaffold(
      body: PageFrame(child: SafeArea(child: body)),
    );
  }
}

class _EpisodeSelection {
  const _EpisodeSelection({required this.episodeIds, required this.all});

  final List<String> episodeIds;
  final bool all;
}

class _EpisodePickerSheet extends StatefulWidget {
  const _EpisodePickerSheet({
    required this.contentTitle,
    required this.mediaType,
    required this.episodes,
  });

  final String contentTitle;
  final String mediaType;
  final List<Map<String, dynamic>> episodes;

  @override
  State<_EpisodePickerSheet> createState() => _EpisodePickerSheetState();
}

class _EpisodePickerSheetState extends State<_EpisodePickerSheet> {
  final Set<String> _selected = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                widget.contentTitle,
                style: theme.textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '勾选要加入播单的节目，或一次加入全部 ${widget.episodes.length} 集。',
                style: theme.textTheme.bodySmall,
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.episodes.length,
                itemBuilder: (context, index) {
                  final episode = widget.episodes[index];
                  final id = asString(episode['id']);
                  return CheckboxListTile.adaptive(
                    value: _selected.contains(id),
                    onChanged: (checked) {
                      setState(() {
                        if (checked == true) {
                          _selected.add(id);
                        } else {
                          _selected.remove(id);
                        }
                      });
                    },
                    secondary: Icon(
                      mediaIcon(widget.mediaType),
                      color: context.palette.brandPrimary,
                    ),
                    title: Text(
                      '${asInt(episode['episodeNo'])}. ${asString(episode['title'])}',
                    ),
                    subtitle: Text(
                      '${durationLabel(asInt(episode['durationSec']))}'
                      '${asBool(episode['mediaAvailable']) ? '' : ' · 缺媒体文件'}',
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(
                        context,
                        _EpisodeSelection(
                          episodeIds: widget.episodes
                              .map((e) => asString(e['id']))
                              .toList(),
                          all: true,
                        ),
                      ),
                      child: const Text('全部加入'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _selected.isEmpty
                          ? null
                          : () => Navigator.pop(
                              context,
                              _EpisodeSelection(
                                episodeIds: _selected.toList(),
                                all: false,
                              ),
                            ),
                      child: Text('加入所选（${_selected.length}）'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistMetaDialog extends StatefulWidget {
  const _PlaylistMetaDialog({this.playlist});

  final PlaylistSummary? playlist;

  @override
  State<_PlaylistMetaDialog> createState() => _PlaylistMetaDialogState();
}

class _PlaylistMetaDialogState extends State<_PlaylistMetaDialog> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _cover;
  late bool _locked;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.playlist?.name ?? '');
    _description = TextEditingController(
      text: widget.playlist?.description ?? '',
    );
    _cover = TextEditingController(text: widget.playlist?.coverUrl ?? '');
    _locked = widget.playlist?.locked ?? false;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _cover.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写播单名称');
      return;
    }
    Navigator.pop(context, {
      'name': name,
      'description': _description.text.trim(),
      'coverUrl': _cover.text.trim(),
      'locked': _locked,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.playlist == null ? '新建播单' : '编辑播单'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: '名称 *',
                hintText: '例如：晚安故事',
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _description,
              maxLength: 200,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '简介',
                hintText: '一句话说明这个播单适合什么时候看',
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _cover,
              decoration: const InputDecoration(
                labelText: '封面地址（可留空）',
                hintText: '留空时使用第一集封面',
                prefixIcon: Icon(Icons.image_outlined),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _locked,
              onChanged: (value) => setState(() => _locked = value),
              title: const Text('家长锁定'),
              subtitle: const Text('锁定后孩子端不显示，需要家长验证才能打开。'),
              secondary: Icon(
                Icons.lock_outline_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: context.palette.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
