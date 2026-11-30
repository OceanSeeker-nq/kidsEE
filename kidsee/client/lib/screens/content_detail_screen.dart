import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../downloads.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'player_screen.dart';

class ContentDetailScreen extends StatefulWidget {
  const ContentDetailScreen({
    super.key,
    required this.contentId,
    this.profileId,
    this.initial,
  });

  final String contentId;
  final String? profileId;
  final ContentItem? initial;

  @override
  State<ContentDetailScreen> createState() => _ContentDetailScreenState();
}

class _ContentDetailScreenState extends State<ContentDetailScreen> {
  ContentItem? _content;
  bool _loading = true;
  bool _favoriteBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _content = widget.initial;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _content == null;
      _error = null;
    });
    try {
      // 单机：本地内容库取详情（含剧集）。
      final data = await (await LocalApp.instance()).contentDetail(
            widget.contentId,
            profileId: widget.profileId,
          );
      if (data == null) throw LocalPlayException('NOT_FOUND', '这个内容不在了');
      if (!mounted) return;
      setState(() {
        _content = ContentItem.fromJson(Map<String, dynamic>.from(data));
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

  Future<void> _toggleFavorite() async {
    final content = _content;
    final profileId = widget.profileId;
    if (content == null || profileId == null || _favoriteBusy) return;
    setState(() => _favoriteBusy = true);
    try {
      // 单机：本地 favorites 表就是唯一数据源。
      final data = await LocalApp.instance();
      await data.setFavoriteContent(profileId, content.id, !content.favorite);
      if (mounted) {
        setState(() => _content = content.copyWith(favorite: !content.favorite));
        showAppSnack(context, content.favorite ? '已取消收藏' : '已加入收藏');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  Episode? get _nextEpisode {
    final episodes = _content?.episodes ?? const <Episode>[];
    if (episodes.isEmpty) return null;
    for (final episode in episodes) {
      if (!episode.completed && episode.mediaAvailable) return episode;
    }
    return episodes.first;
  }

  Future<void> _play(Episode episode) async {
    final content = _content;
    final profileId = widget.profileId;
    if (content == null || profileId == null) return;
    await openPlayer(
      context,
      profileId: profileId,
      episodeId: episode.id,
      mediaType: content.type,
      title: episode.title,
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    return Scaffold(
      backgroundColor: context.palette.backgroundPrimary,
      body: PageFrame(
        maxWidth: 1120,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 10),
                  const BrandMark(size: 34, compact: true, showText: false),
                  const SizedBox(width: 10),
                  Text(
                    '内容详情',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  if (content != null)
                    IconButton(
                      tooltip: content.favorite ? '取消收藏' : '收藏',
                      onPressed: widget.profileId == null ? null : _toggleFavorite,
                      icon: Icon(
                        content.favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        color: content.favorite ? context.palette.error : context.palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _loading && content == null
                  ? const Center(child: LoadingView(message: '正在打开内容…'))
                  : _error != null && content == null
                      ? Center(child: ErrorView(message: _error!, onRetry: _load))
                      : content == null
                          ? const Center(child: EmptyState(title: '内容不见了'))
                          : SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: 34),
                              child: _ContentBody(
                                content: content,
                                nextEpisode: _nextEpisode,
                                onPlayNext: _nextEpisode == null ? null : () => _play(_nextEpisode!),
                                onPlayEpisode: _play,
                                onRefresh: _load,
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContentBody extends StatefulWidget {
  const _ContentBody({
    required this.content,
    required this.nextEpisode,
    required this.onPlayNext,
    required this.onPlayEpisode,
    required this.onRefresh,
  });

  final ContentItem content;
  final Episode? nextEpisode;
  final VoidCallback? onPlayNext;
  final ValueChanged<Episode> onPlayEpisode;
  final Future<void> Function() onRefresh;

  @override
  State<_ContentBody> createState() => _ContentBodyState();
}

class _ContentBodyState extends State<_ContentBody> {
  int _seasonIndex = 0;

  ContentItem get content => widget.content;

  /// 当前季下的剧集；「全季」时返回全部。
  List<Episode> get _visibleEpisodes {
    final seasons = content.seasons;
    if (seasons.isEmpty || _seasonIndex >= seasons.length) return content.episodes;
    final season = seasons[_seasonIndex];
    if (season.isAll) return content.episodes;
    return content.episodes.where((e) => e.seasonId == season.id).toList();
  }

  /// 单机模式的媒体地址就是它本身：
  ///   * 网络地址（`http(s)://`）原样返回
  ///   * 本地文件路径（`file://` / 绝对路径 / 类似 `media/a.mp4` 的相对路径）也原样返回
  /// 单机没有服务器，没有必要再拼 `baseUrl`。
  String _absoluteMediaUrl(String url) => url;

  /// 阶段 2.1：下载一集。
  ///
  /// 先 authorize 拿一个带签名的媒体 URL（列表里的地址不能直接用），
  /// 再交给 DownloadService 存本地，播的时候优先读本地。
  Future<void> _download(Episode episode) async {
    final profileId = AppScope.read(context).activeProfile?.id;
    if (profileId == null) return;

    final existing = DownloadService.itemFor(episode.id);
    if (existing?.status == DownloadStatus.done) {
      showAppSnack(context, '已下载，可在「我的下载」里管理');
      return;
    }

    try {
      // 下载只需媒体地址，不该开播放会话（否则无端开一个会话）。
      final local = await LocalApp.instance();
      final detail = await local.contents.episode(episode.id);
      final raw = (detail?['mediaUrl'] as String?) ?? '';
      final url = _absoluteMediaUrl(raw);
      if (url.isEmpty) {
        if (mounted) showAppSnack(context, '这一集还没有可下载的文件', error: true);
        return;
      }
      if (mounted) {
        showAppSnack(context, '开始下载，完成后可以在「我的下载」里离线看');
      }
      await DownloadService.start(
        episodeId: episode.id,
        title: episode.title,
        coverUrl: content.coverUrl,
        initialUrl: url,
        subtitleUrl: episode.subtitleUrl,
      );
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 走统一断点：原为硬编码的 840（恰好是 expanded 下限），
    // 写成字面量会让“改断点”变成两处维护。
    final wide = Responsive.of(context).useTwoPane;
    final cover = AspectRatio(
      aspectRatio: 16 / 10,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetworkCover(url: content.coverUrl, radius: 26, icon: mediaIcon(content.type)),
          Positioned(
            left: 18,
            top: 18,
            child: Wrap(
              spacing: 7,
              children: [
                Pill(
                  label: '${content.levelCode} · ${content.stage}',
                  color: context.palette.brandPrimary,
                  background: context.palette.surfaceRaised.withValues(alpha: 0.92),
                  compact: true,
                ),
                Pill(
                  label: content.isVideo ? '动画' : '音频',
                  color: content.isVideo ? context.palette.warning : context.palette.categoryPurple,
                  background: context.palette.surfaceRaised.withValues(alpha: 0.92),
                  compact: true,
                ),
              ],
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.48),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 20),
                  const SizedBox(width: 7),
                  Text(
                    '共 ${content.episodeCount} 集',
                    style: theme.textTheme.labelMedium?.copyWith(color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(content.title, style: theme.textTheme.displaySmall),
        if (content.subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(content.subtitle, style: theme.textTheme.bodyLarge?.copyWith(color: context.palette.textSecondary)),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            Pill(label: content.isCore ? '核心内容' : '拓展内容', color: content.isCore ? context.palette.brandPrimary : AppColors.lilac),
            if (content.category.isNotEmpty) Pill(label: content.category, color: context.palette.textSecondary),
            if (content.ageMin > 0 && content.ageMax > 0)
              Pill(label: '${content.ageMin}-${content.ageMax} 岁', color: context.palette.success),
            // 阶段 2.3：U 值难度
            if (content.uValue != null)
              Pill(
                label: '难度 ${content.uValue!.toStringAsFixed(1)}/10',
                color: AppColors.rarityPurple,
              ),
            // 阶段 2.3：剑桥对标
            if (content.cambridgeLabel.isNotEmpty)
              Pill(label: content.cambridgeLabel, color: context.palette.success),
            if (content.viewCount > 0) Pill(label: '已学 ${content.viewCount} 次', color: context.palette.warning),
          ],
        ),
        if (content.description.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            content.description,
            style: theme.textTheme.bodyMedium?.copyWith(color: context.palette.textSecondary, height: 1.7),
          ),
        ],
        if (content.tags.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: content.tags
                .map((tag) => Pill(label: tag, color: context.palette.textSecondary, background: context.palette.borderDefault.withValues(alpha: 0.45), compact: true))
                .toList(),
          ),
        ],
        const SizedBox(height: 20),
        if (widget.nextEpisode == null)
          Text('还没有上传节目。家长可以在家长中心里添加视频或音频。', style: theme.textTheme.bodySmall)
        else
          FilledButton.icon(
            onPressed: widget.onPlayNext,
            icon: Icon(
              widget.nextEpisode!.progressSec > 0
                  ? Icons.play_arrow_rounded
                  : Icons.play_circle_fill_rounded,
              size: 22,
            ),
            label: Text(
              widget.content.episodes.isNotEmpty &&
                      widget.content.episodes.every((e) => e.completed)
                  ? '再看一遍第 ${widget.nextEpisode!.episodeNo} 集'
                  : widget.nextEpisode!.progressSec > 0 && !widget.nextEpisode!.completed
                      ? '继续第 ${widget.nextEpisode!.episodeNo} 集'
                      : '开始第 ${widget.nextEpisode!.episodeNo} 集',
            ),
          ),
        const SizedBox(height: 10),
        Text(
          '音频与视频分别计入每天额度；播放时按真正在看的时长累计。',
          style: theme.textTheme.labelSmall,
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 11, child: cover),
              const SizedBox(width: 26),
              Expanded(flex: 12, child: info),
            ],
          )
        else ...[
          cover,
          const SizedBox(height: 20),
          info,
        ],
        const SizedBox(height: 28),
        SoftCard(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: '节目列表',
                subtitle: '${_visibleEpisodes.length} 集 · 看完一集会自动记录进度',
                icon: Icons.format_list_numbered_rounded,
                action: IconButton(
                  tooltip: '刷新',
                  onPressed: () => widget.onRefresh(),
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ),
              // 多季时显示季切换
              if (content.seasons.length > 1) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: content.seasons.length,
                    separatorBuilder: (context, index) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final season = content.seasons[index];
                      final selected = index == _seasonIndex;
                      return TvFocus(
                        borderRadius: 99,
                        onTap: () => setState(() => _seasonIndex = index),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected ? context.palette.brandSubtle : context.palette.surfacePrimary,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: selected
                                  ? context.palette.success.withValues(alpha: 0.45)
                                  : context.palette.borderDefault,
                            ),
                          ),
                          child: Text(
                            '${season.title}${season.episodeCount > 0 ? ' · ${season.episodeCount}集' : ''}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                              color: selected ? context.palette.brandPrimary : context.palette.textSecondary,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (_visibleEpisodes.isEmpty)
                const EmptyState(
                  title: '这一季还没有节目',
                  message: '请家长在家长中心上传视频或音频文件。',
                  icon: Icons.video_library_outlined,
                )
              else
                ..._visibleEpisodes.map(
                  (episode) => _EpisodeTile(
                    episode: episode,
                    mediaType: content.type,
                    onPlay: () => widget.onPlayEpisode(episode),
                    onDownload: () => _download(episode),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.episode,
    required this.mediaType,
    required this.onPlay,
    this.onDownload,
  });
  final Episode episode;
  final String mediaType;
  final VoidCallback onPlay;

  /// 阶段 2.1：下载/删除下载
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = episode.durationSec <= 0
        ? 0.0
        : (episode.progressSec / episode.durationSec).clamp(0.0, 1.0);
    final color = mediaColor(mediaType);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TvFocus(
        borderRadius: 16,
        onTap: episode.mediaAvailable ? onPlay : null,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: episode.completed ? context.palette.brandSubtle : context.palette.surfaceSecondary.withValues(alpha: context.palette.isDark ? 1 : 0.65),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: episode.completed ? context.palette.success : color.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: episode.completed
                      ? const Icon(Icons.check_rounded, color: Colors.white, size: 22)
                      : Text(
                          '${episode.episodeNo}',
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episode.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          episode.durationLabel,
                          style: theme.textTheme.labelSmall,
                        ),
                        if (episode.progressSec > 0 && !episode.completed) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: AppProgressBar(
                              value: progress,
                              height: 4,
                              color: color,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '${(progress * 100).round()}%',
                            style: theme.textTheme.labelSmall,
                          ),
                        ] else if (episode.completed) ...[
                          const SizedBox(width: 8),
                          Text('已完成', style: theme.textTheme.labelSmall?.copyWith(color: context.palette.success)),
                        ],
                        if (!episode.mediaAvailable) ...[
                          const SizedBox(width: 8),
                          Text('待上传媒体', style: theme.textTheme.labelSmall?.copyWith(color: context.palette.error)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // 阶段 2.1：下载按钮（仅可播放的节目才有意义）
              if (episode.mediaAvailable)
                // 图标小徽标没有文字，必须自带 label；文案说明动作（「下载本集」），
                // 不描述图标（「下载图标」）。
                Semantics(
                  container: true,
                  button: true,
                  label: '下载本集',
                  onTap: onDownload,
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: onDownload,
                    child: _DownloadBadge(episodeId: episode.id),
                  ),
                ),
              const SizedBox(width: 6),
              Icon(
                episode.completed ? Icons.replay_rounded : Icons.play_circle_fill_rounded,
                color: episode.mediaAvailable ? context.palette.brandPrimary : context.palette.textSecondary.withValues(alpha: 0.3),
                size: 30,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 阶段 2.1：下载状态小标记。
///
/// 三种状态：未下载（虚线下载图标）、下载中（转圈）、已下载（实心对勾）。
/// 点击已下载的会提示去「我的下载」里删，避免误删。
class _DownloadBadge extends StatelessWidget {
  const _DownloadBadge({required this.episodeId});

  final String episodeId;

  @override
  Widget build(BuildContext context) {
    final item = DownloadService.itemFor(episodeId);
    final done = item?.status == DownloadStatus.done;
    final downloading = item?.status == DownloadStatus.downloading;

    if (downloading) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      done ? Icons.download_done_rounded : Icons.download_outlined,
      size: 18,
      color: done ? context.palette.success : context.palette.textSecondary,
    );
  }
}
