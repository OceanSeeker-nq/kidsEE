import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../parent_gate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'house_screen.dart';
import 'downloads_screen.dart';
import 'learning_report_screen.dart';
import 'me_entry_card.dart';
import 'content_detail_screen.dart';
import 'parent_screens.dart';
import 'player_screen.dart';

class MeScreen extends StatefulWidget {
  const MeScreen({super.key});

  @override
  State<MeScreen> createState() => _MeScreenState();
}

class _MeScreenState extends State<MeScreen> {
  List<ContentItem> _favorites = [];
  List<HistoryItem> _history = [];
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
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _favorites.isEmpty && _history.isEmpty;
      _error = null;
    });
    try {
      final local = await LocalApp.instance();
      final results = await Future.wait<dynamic>([
        // 内容收藏：走本地 favorites 表（详情页点心收藏写入）。
        // 词卡收藏是另一套 word_favorites，在词句库里。
        local.favoriteContents(profile.id),
        local.history(profile.id),
      ]);
      if (!mounted) return;
      setState(() {
        _favorites = ((results[0] as Map<String, dynamic>)['items'] as List? ?? [])
            .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _history = ((results[1] as Map<String, dynamic>)['items'] as List? ?? [])
            .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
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

  Future<void> _openContent(ContentItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentDetailScreen(
          contentId: item.id,
          profileId: AppScope.read(context).activeProfile?.id,
          initial: item,
        ),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _openHistory(HistoryItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    await openPlayer(
      context,
      profileId: profile.id,
      episodeId: item.episodeId,
      mediaType: item.mediaType,
      title: item.episodeTitle,
    );
    if (mounted) _load();
  }

  /// 长按收藏卡片：二次确认后取消收藏。
  Future<void> _removeFavorite(ContentItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '取消收藏',
      message: '确定把「${item.title}」从收藏里移除吗？',
      confirmLabel: '移除',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      final data = await LocalApp.instance();
      await data.setFavoriteContent(profile.id, item.id, false);
      if (!mounted) return;
      setState(() => _favorites = _favorites.where((e) => e.id != item.id).toList(growable: false));
      showAppSnack(context, '已取消收藏');
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }

  /// B5：删除单条播放历史（长按触发）。
  Future<void> _deleteHistory(HistoryItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '从最近播放里删掉？',
      message: '只删掉这条记录，内容本身还在。下次再看会重新出现。',
      confirmLabel: '删掉',
    );
    if (!ok || !mounted) return;
    try {
      // 单机：同时清掉 history 与 watch_progress（续播位置属于历史的一部分）。
      await (await LocalApp.instance()).deleteHistoryItem(profile.id, item.episodeId);
      if (!mounted) return;
      setState(() {
        _history = _history.where((h) => h.episodeId != item.episodeId).toList();
      });
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  /// B5：清空全部播放历史。
  Future<void> _clearHistory() async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '清空全部播放记录？',
      message: '清空后就不知道上次看到哪了，内容和学习进度不会受影响。',
      confirmLabel: '清空',
    );
    if (!ok || !mounted) return;
    try {
      await (await LocalApp.instance()).clearHistory(profile.id);
      if (!mounted) return;
      setState(() => _history = []);
      showAppSnack(context, '播放记录已清空');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _openParent() async {
    final allowed = await ensureParentAccess(context, force: true);
    if (!allowed || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ParentShell()));
    if (mounted) {
      try {
        await AppScope.read(context).refreshProfiles();
      } catch (_) {}
      _load();
    }
  }

  Future<void> _switchProfile() async {
    if (!mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: '换一个孩子？',
      message: '会回到选择孩子的页面。当前页面未保存的操作会丢失。',
      confirmLabel: '换一个',
    );
    if (!ok || !mounted) return;
    await AppScope.read(context).switchProfile();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final profile = state.activeProfile;
    if (profile == null) return const SizedBox.shrink();
    final r = Responsive.of(context);
    // 宽屏两栏（左档案 / 右设置）。阈值用 useTwoPane（840dp）
    // 而不是原来的 1060：平板竖屏 840–1059 一直是单列堆叠，
    // 白白浪费了横向空间。
    final wide = r.useTwoPane;
    return PageFrame(
      padded: false,
      child: RefreshIndicator(
        onRefresh: _load,
        color: context.palette.success,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(wide ? 32 : 18, 26, wide ? 32 : 18, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('我的小天地', style: theme.textTheme.displaySmall),
              const SizedBox(height: 5),
              Text('收藏喜欢的内容，也可以换一个孩子或进入家长中心。', style: theme.textTheme.bodySmall),
              const SizedBox(height: 20),
              // 阶段 3：成长小屋 + 启蒙报告入口
              Row(
                children: [
                  Expanded(
                    child: MeEntryCard(
                      icon: Icons.park_rounded,
                      title: '成长小屋',
                      subtitle: '看看小树长大了没',
                      color: context.palette.brandPrimary,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const HouseScreen()),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MeEntryCard(
                      icon: Icons.insights_rounded,
                      title: '启蒙报告',
                      subtitle: '词汇、开口、互动',
                      color: context.palette.categoryPurple,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const LearningReportScreen()),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // 阶段 2.1（C2）：我的下载入口
              MeEntryCard(
                icon: Icons.download_rounded,
                title: '我的下载',
                subtitle: '断网也能看，出门不卡',
                color: context.palette.success,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DownloadsScreen()),
                ),
              ),
              const SizedBox(height: 20),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 9, child: _ProfilePanel(profile: profile, onSwitch: _switchProfile, onParent: _openParent)),
                    const SizedBox(width: 20),
                    Expanded(flex: 11, child: _SettingsPanel(tvMode: state.tvMode, onTvMode: state.setTvMode)),
                  ],
                )
              else ...[
                _ProfilePanel(profile: profile, onSwitch: _switchProfile, onParent: _openParent),
                const SizedBox(height: 16),
                _SettingsPanel(tvMode: state.tvMode, onTvMode: state.setTvMode),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: SectionHeader(
                      title: '我的收藏',
                      subtitle: _loading ? '正在加载…' : '${_favorites.length} 个内容',
                      icon: Icons.favorite_rounded,
                    ),
                  ),
                  TextButton(
                    onPressed: _load,
                    child: const Text('刷新'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_error != null)
                SoftCard(
                  child: ErrorView(message: _error!, onRetry: _load),
                )
              else if (_loading && _favorites.isEmpty)
                const SoftCard(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: LoadingView(message: '正在读取收藏…'),
                  ),
                )
              else if (_favorites.isEmpty)
                const SoftCard(
                  child: EmptyState(
                    title: '还没有收藏',
                    message: '打开一个内容，点右上角的爱心就会出现在这里。',
                    icon: Icons.favorite_border_rounded,
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _favorites.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: r.gridColumns,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.82,
                  ),
                  itemBuilder: (context, index) => _FavoriteCard(
                    item: _favorites[index],
                    onTap: () => _openContent(_favorites[index]),
                    onLongPress: () => _removeFavorite(_favorites[index]),
                  ),
                ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: SectionHeader(
                      title: '最近播放',
                      subtitle: _history.isEmpty ? '还没有播放记录' : '长按一条可以删掉',
                      icon: Icons.history_rounded,
                    ),
                  ),
                  if (_history.isNotEmpty)
                    TextButton.icon(
                      onPressed: _clearHistory,
                      style: TextButton.styleFrom(
                        foregroundColor: context.palette.textSecondary,
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                      label: const Text('清空'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SoftCard(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                child: _history.isEmpty
                    ? const EmptyState(
                        title: '还没有播放记录',
                        message: '今天从计划里选一个内容开始吧。',
                        icon: Icons.play_circle_outline_rounded,
                      )
                    : Column(
                        children: _history.take(10).map((item) {
                          final progress = item.durationSec <= 0
                              ? 0.0
                              : (item.positionSec / item.durationSec).clamp(0.0, 1.0);
                          return TvFocus(
                            borderRadius: 14,
                            onTap: () => _openHistory(item),
                            onLongPress: () => _deleteHistory(item),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(11),
                                    child: SizedBox(
                                      width: 64,
                                      height: 48,
                                      child: NetworkCover(url: item.coverUrl, radius: 11, icon: mediaIcon(item.mediaType)),
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.episodeTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall,
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${item.contentTitle} · ${item.levelCode}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall,
                                        ),
                                        const SizedBox(height: 5),
                                        AppProgressBar(value: progress, height: 3, color: mediaColor(item.mediaType)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    '${(progress * 100).round()}%',
                                    style: theme.textTheme.labelSmall,
                                  ),
                                  const SizedBox(width: 7),
                                  Icon(
                                    Icons.play_circle_fill_rounded,
                                    color: context.palette.brandPrimary,
                                    size: 26,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
              ),
              const SizedBox(height: 22),
              Center(
                child: TextButton.icon(
                  onPressed: _switchProfile,
                  style: TextButton.styleFrom(
                    foregroundColor: context.palette.textSecondary,
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 17),
                  label: const Text('切换孩子'),
                ),
              ),
              const SizedBox(height: 4),
              Center(
                child: Text(
                  '小芽成长家庭版 1.0.0 · 私有部署',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: context.palette.textSecondary.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfilePanel extends StatelessWidget {
  const _ProfilePanel({required this.profile, required this.onSwitch, required this.onParent});
  final Profile profile;
  final VoidCallback onSwitch;
  final VoidCallback onParent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = profile.color;
    return SoftCard(
      padding: const EdgeInsets.all(22),
      color: context.palette.surfacePrimary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 37,
                backgroundColor: color.withValues(alpha: 0.18),
                child: Text(profile.avatar, style: const TextStyle(fontSize: 38)),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(profile.name, style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 4),
                    Text(
                      '${profile.levelCode} · ${profile.level?.name ?? ''}'.trim(),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Pill(
                label: '⭐ ${profile.stars}',
                color: context.palette.dataGold,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            profile.level?.description ?? '每一次看和听，都在为语言打底。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onSwitch,
                  icon: const Icon(Icons.switch_account_rounded, size: 19),
                  label: const Text('切换孩子'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onParent,
                  icon: const Icon(Icons.lock_outline_rounded, size: 18),
                  label: const Text('家长中心'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({required this.tvMode, required this.onTvMode});
  final bool tvMode;
  final ValueChanged<bool> onTvMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('本机设置', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: tvMode,
            onChanged: onTvMode,
            title: const Text('电视大屏模式'),
            subtitle: const Text('放大文字和按钮，更适合遥控器操作。'),
            secondary: Icon(
              Icons.tv_rounded,
              color: context.palette.brandPrimary,
            ),
          ),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.cleaning_services_outlined,
              color: context.palette.brandPrimary,
            ),
            title: const Text('数据说明'),
            subtitle: const Text('所有学习记录只保存在这台设备本地，不上传到任何服务器。'),
          ),
        ],
      ),
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  const _FavoriteCard({required this.item, required this.onTap, this.onLongPress});
  final ContentItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TvFocus(
      borderRadius: 18,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        decoration: BoxDecoration(
          color: context.palette.surfacePrimary,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.palette.borderDefault),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NetworkCover(url: item.coverUrl, radius: 0, icon: mediaIcon(item.type)),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Pill(
                      label: item.levelCode,
                      color: context.palette.brandPrimary,
                      // 封面浮标：底色必须是不透明表面色。
                      background: context.palette.surfaceRaised.withValues(
                        alpha: 0.9,
                      ),
                      compact: true,
                    ),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Icon(mediaIcon(item.type), color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    '${item.isVideo ? '动画' : '音频'} · ${item.episodeCount} 集',
                    style: theme.textTheme.labelSmall,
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
