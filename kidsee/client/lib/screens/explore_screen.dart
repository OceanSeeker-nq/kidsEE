import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../ukids_child_theme.dart';
import '../widgets.dart';
import '../widgets/child_explore_layout.dart';
import '../widgets/ukids_loading.dart';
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
  List<CollectionSummary> _collections = [];
  bool _loading = true;
  String? _error;
  bool _started = false;
  int _seenContentVersion = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 内容库版本变了（导入/删除了资源） → 重新加载货架。
    final ver = AppScope.read(context).contentVersion;
    final versionChanged =
        _seenContentVersion != -1 && _seenContentVersion != ver;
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
        local.contentList(
          profileId: profile.id,
          form: 'audio_album',
          limit: 12,
        ),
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
      List<ContentItem> parse(Map<String, dynamic> data) =>
          (data['items'] as List? ?? [])
              .map(
                (e) =>
                    ContentItem.fromJson(Map<String, dynamic>.from(e as Map)),
              )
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
      var english = allVideos
          .where((c) => c.language.toLowerCase().contains('en'))
          .toList();
      if (english.isEmpty) {
        english = allVideos.where((c) => c.levelId <= levelMax).toList();
      }
      english = english.take(12).toList();
      final cols = (results[6]['items'] as List? ?? [])
          .map(
            (e) =>
                CollectionSummary.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .where((c) => c.itemCount > 0)
          .toList();

      if (!mounted) return;
      setState(() {
        _series = parse(results[0]);
        _films = parse(results[1]);
        _albums = parse(results[2]);
        _nursery = parse(results[3]);
        _english = english;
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

  void _openList({
    String? form,
    String? type,
    String? audioScene,
    String title = '',
  }) {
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
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const WordsScreen()));
  }

  void _openFilmZone() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const FilmZoneScreen()));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      // 原版加载动画。
      return Container(
        color: UkidsChildColors.bg,
        child: const UkidsLoading(message: '正在整理货架…'),
      );
    }
    if (_error != null && _series.isEmpty) {
      return PageFrame(
        child: ErrorView(message: _error!, onRetry: _load),
      );
    }

    // 全部货架都空：新部署/还没导入资源。给一个明确的引导，而不是一张孤卡片。
    final allEmpty =
        _series.isEmpty &&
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

    // 原版探索页：左右两栏 + 底部横滑菜单（见 child_explore_layout.dart）。
    return Container(
      color: UkidsChildColors.bg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: ChildExploreLayout(
          recommended: _series.isNotEmpty ? _series : _english,
          levelItems: _english.isNotEmpty ? _english : _series,
          collections: _collections,
          onTapItem: _open,
          onOpenAll: (form, title) =>
              _openList(form: form, type: 'video', title: title),
          onTapMenu: _onMenu,
        ),
      ),
    );
  }

  /// 底部菜单点击：跳到对应的内容列表。
  void _onMenu(String key) {
    switch (key) {
      case 'video':
        _openList(form: 'series', type: 'video', title: '动画');
        break;
      case 'film':
        _openFilmZone();
        break;
      case 'audio':
        _openList(form: 'audio_album', type: 'audio', title: '熏听');
        break;
      case 'playlist':
        _openList(type: 'video', title: '播单');
        break;
      case 'plan':
        _openWords();
        break;
      case 'expand':
        _openList(type: 'video', title: '拓展');
        break;
    }
  }
}
