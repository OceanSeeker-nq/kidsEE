import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'collection_screen.dart';
import 'content_detail_screen.dart';
import 'film_zone_screen.dart';
import 'library_screen.dart';
import 'words_screen.dart';

/// 探索页：与原版"探索"Tab 同构的分区货架。
///
/// 分区顺序对齐原版：
///   动画 / 电影 / 听听 / 英文分级 / 主题 / 我的播单
/// 每个分区是一行横向卡片，点"查看全部"进入完整列表（复用 LibraryScreen）。
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  List<ContentItem> _series = [];
  List<ContentItem> _films = [];
  List<ContentItem> _albums = [];
  List<ContentItem> _nursery = [];
  List<ContentItem> _english = [];
  List<Map<String, dynamic>> _scenes = [];
  List<CollectionSummary> _collections = [];
  bool _loading = true;
  String? _error;
  /// 英文货架是否真的是「纯英文内容」（否则是级别回退，标题要如实改）。
  bool _englishIsReal = false;
  bool _started = false;
  int _seenContentVersion = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 内容库版本变了（导入/删除了资源） → 重新加载货架。
    final ver = AppScope.read(context).contentVersion;
    final versionChanged = _seenContentVersion != -1 && _seenContentVersion != ver;
    _seenContentVersion = ver;
    if (!_started || versionChanged) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _series.isEmpty;
      _error = null;
    });
    try {
      // 单机：五个货架 + 分类 + 合集全走本地。
      //
      // 本地签名与后端的差异（逐条对应）：
      //   * `contentList` 没有 `levelOnly`（本地不按级别上限过滤，总是全量），
      //     所以视频货架只传 `type: 'video'`，语义与 `levelOnly: false` 等价。
      //   * `collections.list()` 直接返回 `List<Map>`，包成 `{items: ...}` 以对齐
      //     后端 `/collections` 的形状（下面的 `cols` 解析用 `results[6]['items']`）。
      //   * `categories()` 本地返回 `{items: [...]}`（只有 category/type/count），
      //     没有后端才有的 `audioScenes`；场景货架因此为空自动隐藏。
      final local = await LocalApp.instance();
      final results = await Future.wait<Map<String, dynamic>>([
        local.contentList(profileId: profile.id, form: 'series', limit: 12),
        local.contentList(profileId: profile.id, form: 'film', limit: 12),
        local.contentList(profileId: profile.id, form: 'audio_album', limit: 12),
        local.contentList(profileId: profile.id, form: 'nursery', limit: 12),
        local.contentList(profileId: profile.id, type: 'video', limit: 60),
        local.categories(),
        local.collections.list().then(
              (items) => <String, dynamic>{
                'items': items
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList(growable: false),
              },
            ),
      ]);
      List<ContentItem> parse(Map<String, dynamic> data) => (data['items'] as List? ?? [])
          .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      // 「英文分级」货架（修复 P1）：
      // 原逻辑只看 content.language 是否含 'en'，但演示数据里所有内容的
      // language 都是 'zh'（中文标题 + 英文原声 + 中文字幕），导致货架永远为空。
      //
      // 改成两级回退：
      //   1. language 含 en —— 真正的纯英文内容
      //   2. 退化成「当前级别及以下的 video 内容」—— 保证货架不空
      // 第二级是关键：家庭版内容库小，不能让一个核心货架长期空着。
      // （注：ContentItem 没有 subtitles 字段，字幕在 Episode 上，所以不做字幕级判定）
      final allVideos = parse(results[4]);
      final levelMax = profile.currentLevelId;
      var english = allVideos.where((c) => c.language.toLowerCase().contains('en')).toList();
      final englishIsReal = english.isNotEmpty;
      if (english.isEmpty) {
        english = allVideos.where((c) => c.levelId <= levelMax).toList();
      }
      english = english.take(12).toList();
      final rawScenes = (results[5]['audioScenes'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => (e['audio_scene']?.toString() ?? '').isNotEmpty)
          .toList();
      final cols = (results[6]['items'] as List? ?? [])
          .map((e) => CollectionSummary.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((c) => c.itemCount > 0)
          .toList();

      if (!mounted) return;
      setState(() {
        _series = parse(results[0]);
        _films = parse(results[1]);
        _albums = parse(results[2]);
        _nursery = parse(results[3]);
        _english = english;
        _englishIsReal = englishIsReal;
        _scenes = rawScenes;
        _collections = cols;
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

  Future<void> _open(ContentItem item) async {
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

  void _openList({String? form, String? type, String? audioScene, String title = ''}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LibraryScreen(
          initialForm: form,
          initialType: type,
          initialAudioScene: audioScene,
          title: title,
        ),
      ),
    );
  }

  void _openWords() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WordsScreen()));
  }

  void _openFilmZone() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FilmZoneScreen()),
    );
  }

  void _openCollection(CollectionSummary collection) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectionScreen(
          collectionId: collection.id,
          initialSummary: collection,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;

    if (_loading) {
      return const PageFrame(child: LoadingView(message: '正在整理货架…'));
    }
    if (_error != null && _series.isEmpty) {
      return PageFrame(child: ErrorView(message: _error!, onRetry: _load));
    }

    // 全部货架都空：新部署/还没导入资源。给一个明确的引导，而不是一张孤卡片。
    final allEmpty = _series.isEmpty &&
        _films.isEmpty &&
        _albums.isEmpty &&
        _nursery.isEmpty &&
        _english.isEmpty &&
        _collections.isEmpty;
    if (allEmpty) {
      return PageFrame(
        child: Center(
          child: EmptyState(
            title: '还没有可看的内容',
            message: '请家长在「家长中心 → 我的 → 资源库」导入资源包，\n导入后内容和词卡会出现在这里。',
            icon: Icons.video_library_outlined,
          ),
        ),
      );
    }

    return PageFrame(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 22, pad, 40),
          children: [
            // 顶部标题
            Row(
              children: [
                Expanded(child: Text('探索', style: theme.textTheme.displaySmall)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '按孩子当前级别挑选，家长禁看的内容不会出现在这里。',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: 18),

            // 词句库入口卡片
            TvFocus(
              borderRadius: 20,
              onTap: _openWords,
              child: Builder(
                builder: (context) {
                  final p = context.palette;
                  return Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  // 浅紫 → 浅绿的主题渐变：深色下换成深紫 → 品牌浅底。
                  gradient: LinearGradient(
                    colors: p.isDark
                        ? [const Color(0xFF2E2A44), p.brandSubtle]
                        : [AppColors.softLilac, context.palette.brandSubtle],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: p.borderDefault),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.surfacePrimary.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.abc_rounded,
                        color: p.categoryPurple,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('词句库', style: theme.textTheme.titleMedium),
                          const SizedBox(height: 3),
                          Text(
                            '复习单词、跟读录音、看今天的新收获',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                  ],
                ),
                  );
                },
              ),
            ),
            const SizedBox(height: 26),

            // 空货架不显示：demo/新部署时没有电影或听听内容，
            // 显示“这里还没有内容”会让页面显得残缺。
            if (_series.isNotEmpty)
              _Shelf(
                title: '动画',
                subtitle: '剧集与连续故事',
                icon: Icons.movie_filter_rounded,
                items: _series,
                onOpenAll: () => _openList(form: 'series', type: 'video', title: '动画'),
                onTapItem: _open,
              ),
            if (_films.isNotEmpty)
              _Shelf(
                title: '电影',
                subtitle: '一次看完的长片',
                icon: Icons.theaters_rounded,
                items: _films,
                onOpenAll: _openFilmZone,
                onTapItem: _open,
              ),
            if (_albums.isNotEmpty)
              _Shelf(
                title: '听听',
                subtitle: _sceneSubtitle(),
                icon: Icons.headphones_rounded,
                items: _albums,
                onOpenAll: () => _openList(form: 'audio_album', type: 'audio', title: '听听'),
                onTapItem: _open,
                headerExtra: _sceneChips(),
              ),
            if (_nursery.isNotEmpty)
              _Shelf(
                title: '儿歌',
                subtitle: '跟着节奏一起唱',
                icon: Icons.music_note_rounded,
                items: _nursery,
                onOpenAll: () => _openList(form: 'nursery', type: 'audio', title: '儿歌'),
                onTapItem: _open,
              ),
            if (_english.isNotEmpty)
              _Shelf(
                title: _englishIsReal ? '英文分级' : '按级别推荐',
                subtitle: _englishIsReal ? '原声输入，按级别递进' : '当前级别适合看的内容',
                icon: _englishIsReal ? Icons.translate_rounded : Icons.stairs_rounded,
                items: _english,
                onOpenAll: () => _openList(
                  type: 'video',
                  title: _englishIsReal ? '英文分级' : '按级别推荐',
                ),
                onTapItem: _open,
              ),
            if (_collections.isNotEmpty)
              _CollectionShelf(
                collections: _collections,
                onTap: _openCollection,
              ),
          ],
        ),
      ),
    );
  }

  String _sceneSubtitle() {
    if (_scenes.isEmpty) return '熏听、叫早、哄睡';
    final labels = <String>[];
    for (final row in _scenes) {
      final scene = row['audio_scene']?.toString() ?? '';
      switch (scene) {
        case 'morning':
          labels.add('叫早');
          break;
        case 'bedtime':
          labels.add('哄睡');
          break;
        case 'commute':
          labels.add('路上');
          break;
        case 'review':
          labels.add('复习');
          break;
      }
    }
    return labels.isEmpty ? '熏听、叫早、哄睡' : labels.join(' · ');
  }

  /// 听听场景快捷入口：点一下直接进只含这个场景的列表页。
  Widget? _sceneChips() {
    if (_scenes.isEmpty) return null;
    final codes = _scenes.map((e) => e['audio_scene']?.toString() ?? '').toSet();
    final shown = audioSceneOptions.where((o) => codes.contains(o.code)).toList();
    if (shown.isEmpty) return null;
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [
        for (final o in shown)
          _SceneChip(
            label: o.label,
            icon: o.icon,
            onTap: () => _openList(
              form: 'audio_album',
              type: 'audio',
              audioScene: o.code,
              title: '听听 · ${o.label}',
            ),
          ),
      ],
    );
  }
}

class _Shelf extends StatelessWidget {
  const _Shelf({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.items,
    required this.onOpenAll,
    required this.onTapItem,
    this.headerExtra,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<ContentItem> items;
  final VoidCallback onOpenAll;
  final void Function(ContentItem) onTapItem;

  /// 货架标题下的额外内容（如听听场景快捷入口）。
  final Widget? headerExtra;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 卡片由封面 + 标题区 + 标签区组成。
    // 之前 250/220 不够高，卡片底部被切掉，这里按内容实际需要给足。
    final height = MediaQuery.sizeOf(context).height;
    final cardHeight = height >= 800 ? 300.0 : 268.0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: context.palette.brandPrimary),
              const SizedBox(width: 9),
              Text(title, style: theme.textTheme.headlineSmall),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ),
              TextButton(
                onPressed: onOpenAll,
                child: const Text('查看全部'),
              ),
            ],
          ),
          SizedBox(height: 10),
          if (headerExtra != null) ...[
            headerExtra!,
            SizedBox(height: 10),
          ],
          if (items.isEmpty)
            Container(
              height: 84,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.palette.surfacePrimary,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: context.palette.borderDefault.withValues(
                    alpha: context.palette.isDark ? 1 : 0.8,
                  ),
                ),
              ),
              child: Text('这里还没有内容', style: theme.textTheme.labelSmall),
            )
          else
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return SizedBox(
                    width: cardHeight * 0.72,
                    child: ContentGridCard(item: item, onTap: () => onTapItem(item)),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// 听听场景快捷入口胶囊。
class _SceneChip extends StatelessWidget {
  const _SceneChip({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: p.borderDefault),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: p.brandPrimary),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: p.brandPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 主题货架：横向排列的主题卡片。
class _CollectionShelf extends StatelessWidget {
  const _CollectionShelf({required this.collections, required this.onTap});

  final List<CollectionSummary> collections;
  final void Function(CollectionSummary) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.collections_bookmark_rounded, size: 20, color: AppColors.lilac),
              const SizedBox(width: 9),
              Text('主题', style: theme.textTheme.headlineSmall),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '按场景或兴趣挑的一套内容',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 108,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: collections.length,
              separatorBuilder: (_, __) => SizedBox(width: 12),
              itemBuilder: (context, index) {
                final c = collections[index];
                return SizedBox(
                  width: 240,
                  child: TvFocus(
                    borderRadius: 18,
                    onTap: () => onTap(c),
                    child: Builder(builder: (context) {
                      final p = context.palette;
                      return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: p.isDark
                              ? [const Color(0xFF2E2A44), p.brandSubtle]
                              : [AppColors.softLilac, context.palette.brandSubtle],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: p.borderDefault),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: p.surfacePrimary.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: c.icon.isNotEmpty
                                ? Text(c.icon, style: TextStyle(fontSize: 22))
                                : Icon(
                                    Icons.auto_stories_rounded,
                                    color: p.categoryPurple,
                                    size: 22,
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  c.subtitle.isNotEmpty ? c.subtitle : '${c.itemCount} 个内容',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      );
                    }),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
