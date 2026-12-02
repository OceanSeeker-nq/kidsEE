import 'package:flutter/material.dart';

import '../errors.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../parent_gate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'player_screen.dart';

class PlaylistDetailScreen extends StatefulWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    required this.profileId,
    this.initial,
  });

  final String playlistId;
  final String profileId;
  final PlaylistSummary? initial;

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  PlaylistSummary? _summary;
  List<Episode> _items = [];
  bool _loading = true;
  bool _locked = false;
  String? _error;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _summary = widget.initial;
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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 单机：本地播单详情（锁定只看 playlists.locked 位）。
      final detail = await (await LocalApp.instance()).playlists.detail(widget.playlistId);
      if (detail == null) throw ApiException(0, 'NOT_FOUND', '这个播单不在了');
      if (!mounted) return;
      final parsed = PlaylistDetail.fromJson(Map<String, dynamic>.from(detail));
      setState(() {
        _summary = parsed.summary;
        _items = parsed.items;
        _locked = false;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _locked = error.code == 'PLAYLIST_LOCKED' || error.statusCode == 403;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _unlock() async {
    final ok = await ensureParentAccess(context, force: true);
    if (ok && mounted) await _load();
  }

  Future<void> _play(int index) async {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    await openPlayer(
      context,
      profileId: widget.profileId,
      episodeId: item.id,
      mediaType: item.mediaType,
      title: item.title,
      queue: _items,
    );
    if (mounted) await _load();
  }

  Future<void> _playAll() async {
    if (_items.isEmpty) return;
    final nextIndex = _items.indexWhere((e) => !e.completed);
    await _play(nextIndex < 0 ? 0 : nextIndex);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 原为 `width >= 760 ? 26 : 12` 的左右边距，改由统一自适应体系给出。
    final pad = Responsive.of(context).pagePadding;
    final summary = _summary;
    return Scaffold(
      body: PageFrame(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            color: context.palette.success,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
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
                      child: Text(
                        '家庭播单',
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
                const SizedBox(height: 10),
                if (_loading && summary == null)
                  const SoftCard(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 70),
                      child: LoadingView(message: '正在读取播单…'),
                    ),
                  )
                else if (_locked)
                  SoftCard(
                    child: Column(
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 40,
                          color: context.palette.brandPrimary,
                        ),
                        const SizedBox(height: 10),
                        Text('这个播单需要家长解锁', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 6),
                        Text(
                          _error ?? '请和家长一起打开。',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _unlock,
                          icon: const Icon(Icons.lock_open_rounded),
                          label: const Text('请家长解锁'),
                        ),
                      ],
                    ),
                  )
                else if (_error != null)
                  SoftCard(
                    child: ErrorView(message: _error!, onRetry: _load),
                  )
                else if (summary != null) ...[
                  SoftCard(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 128,
                          height: 96,
                          child: NetworkCover(
                            url: summary.coverUrl,
                            radius: 18,
                            icon: Icons.queue_music_rounded,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                summary.name,
                                style: theme.textTheme.headlineMedium,
                              ),
                              if (summary.description.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  summary.description,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                '${summary.itemCount} 集 · ${durationLabel(summary.totalDurationSec)}',
                                style: theme.textTheme.labelSmall,
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: _items.isEmpty ? null : _playAll,
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(
                                  _items.any((e) => !e.completed)
                                      ? '从没看完的开始'
                                      : '从头播放',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SoftCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SectionHeader(
                          title: '节目列表',
                          subtitle: '按顺序连续播放，播放时长会计入每日额度',
                          icon: Icons.format_list_numbered_rounded,
                        ),
                        const SizedBox(height: 8),
                        if (_items.isEmpty)
                          const EmptyState(
                            title: '这个播单还没有节目',
                            message: '请家长在家长中心的「播单」里添加内容。',
                            icon: Icons.playlist_add_rounded,
                          )
                        else
                          for (var i = 0; i < _items.length; i++)
                            InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _play(i),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 30,
                                      child: _items[i].completed
                                          ? Icon(
                                              Icons.check_circle_rounded,
                                              size: 19,
                                              color: context.palette.success,
                                            )
                                          : Text(
                                              '${i + 1}',
                                              textAlign: TextAlign.center,
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    color: context
                                                        .palette
                                                        .textSecondary,
                                                  ),
                                            ),
                                    ),
                                    const SizedBox(width: 6),
                                    SizedBox(
                                      width: 82,
                                      height: 58,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          NetworkCover(
                                            url: _items[i].coverUrl,
                                            radius: 11,
                                            icon: mediaIcon(
                                              _items[i].mediaType,
                                            ),
                                          ),
                                          if (_items[i].progressSec > 0 &&
                                              !_items[i].completed)
                                            Align(
                                              alignment: Alignment.bottomCenter,
                                              child: ClipRRect(
                                                borderRadius:
                                                    const BorderRadius.vertical(
                                                      bottom: Radius.circular(
                                                        11,
                                                      ),
                                                    ),
                                                child: LinearProgressIndicator(
                                                  value:
                                                      _items[i].durationSec <= 0
                                                      ? 0
                                                      : (_items[i].progressSec /
                                                                _items[i]
                                                                    .durationSec)
                                                            .clamp(0.0, 1.0),
                                                  minHeight: 3,
                                                  // 叠在封面图上的进度条：底色跟随图片，保持白/黄高对比。
                                                  backgroundColor:
                                                      Colors.black26,
                                                  color: context.palette.accent,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _items[i].title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleSmall,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${_items[i].contentTitle.isEmpty ? '' : '${_items[i].contentTitle} · '}${durationLabel(_items[i].durationSec)}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelSmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      _items[i].mediaType == 'audio'
                                          ? Icons.headphones_rounded
                                          : Icons.play_circle_outline_rounded,
                                      color: context.palette.brandPrimary,
                                      size: 22,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
