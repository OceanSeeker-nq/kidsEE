import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'content_detail_screen.dart';
import 'library_screen.dart';

/// 电影专区：把 `form = film` 的内容单独编排成一页。
///
/// 与探索页的电影货架区别：
///   - 货架只放横向几张卡，专区分「本周新片 / 按级别」两段编排
///   - 首屏是大图 banner，适合在电视上以 10 英尺 UI 观看
///   - 支持按级别筛选，孩子当前级别置顶
class FilmZoneScreen extends StatefulWidget {
  const FilmZoneScreen({super.key});

  @override
  State<FilmZoneScreen> createState() => _FilmZoneScreenState();
}

class _FilmZoneScreenState extends State<FilmZoneScreen> {
  List<ContentItem> _films = [];
  List<Level> _levels = [];
  int? _levelFilter;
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
      _loading = _films.isEmpty;
      _error = null;
    });
    try {
      // 单机：本地内容库里挑电影（分类 / 标题里带「电影 / 影」的）。
      final results = await Future.wait<dynamic>([
        (await LocalApp.instance()).contentList(
          profileId: profile.id,
          form: 'film',
          type: 'video',
          levelId: _levelFilter,
          limit: 60,
        ),
        state.loadLevels(),
      ]);
      if (!mounted) return;
      setState(() {
        _films = ((results[0] as Map<String, dynamic>)['items'] as List? ?? [])
            .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _levels = results[1] as List<Level>;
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

  void _setLevel(int? id) {
    if (_levelFilter == id) return;
    setState(() => _levelFilter = id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;
    final state = AppScope.of(context);

    if (_loading) {
      return const PageFrame(child: LoadingView(message: '正在放映厅找片子…'));
    }
    if (_error != null && _films.isEmpty) {
      return PageFrame(child: ErrorView(message: _error!, onRetry: _load));
    }

    // 本周新片：取列表前 3 作为编排位（后端已按推荐度排序）
    final featured = _films.take(3).toList();
    // 其余按级别分组，仅展示非空分组
    final byLevel = <String, List<ContentItem>>{};
    for (final f in _films) {
      final key = f.levelCode.isEmpty ? '其他' : f.levelCode;
      byLevel.putIfAbsent(key, () => []).add(f);
    }
    final levelKeys = byLevel.keys.toList()..sort();
    final currentLevelCode = state.activeProfile?.level?.code ?? '';

    return PageFrame(
      child: RefreshIndicator(
        onRefresh: _load,
        color: context.palette.success,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
          children: [
            // 标题 + 返回
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.arrow_back_rounded, color: context.palette.textPrimary),
                  tooltip: '返回',
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('电影专区', style: theme.textTheme.displaySmall),
                      SizedBox(height: 3),
                      Text(
                        '一次看完的长片，适合周末一起看',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Pill(
                  label: '${_films.length} 部',
                  icon: Icons.theaters_rounded,
                  color: context.palette.categoryPurple,
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 级别筛选
            if (_levels.isNotEmpty) ...[
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _LevelChip(
                      label: '全部级别',
                      selected: _levelFilter == null,
                      onTap: () => _setLevel(null),
                    ),
                    for (final l in _levels) ...[
                      const SizedBox(width: 7),
                      _LevelChip(
                        label: l.code,
                        highlight: l.code == currentLevelCode,
                        selected: _levelFilter == l.id,
                        onTap: () => _setLevel(l.id),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (_films.isEmpty) ...[
              const SizedBox(height: 40),
              const EmptyState(
                title: '这个级别还没有电影',
                message: '家长可以在「内容管理」里把长片的形式设为「电影」，就会出现在这里。',
                icon: Icons.theaters_outlined,
              ),
            ] else ...[
              // 本周新片
              if (featured.isNotEmpty) ...[
                const SectionHeader(
                  title: '本周新片',
                  subtitle: '一起看的长片',
                  icon: Icons.local_fire_department_rounded,
                ),
                const SizedBox(height: 12),
                _FeaturedRow(items: featured, onTap: _open),
                const SizedBox(height: 26),
              ],

              // 按级别编排；筛选后只剩一个级别时直接给网格
              if (_levelFilter == null && levelKeys.length > 1)
                for (final key in levelKeys)
                  _FilmShelf(
                    title: key == '其他' ? '更多电影' : '$key 适合',
                    items: byLevel[key]!,
                    onTap: _open,
                    onOpenAll: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => LibraryScreen(
                          initialForm: 'film',
                          initialType: 'video',
                          title: '电影 · $key',
                        ),
                      ),
                    ),
                  )
              else
                _FilmGrid(items: _films, onTap: _open),
            ],
          ],
        ),
      ),
    );
  }
}

/// 大图推荐位：电视上 10 英尺可视，首页第一张放大。
class _FeaturedRow extends StatelessWidget {
  const _FeaturedRow({required this.items, required this.onTap});
  final List<ContentItem> items;
  final void Function(ContentItem) onTap;

  @override
  Widget build(BuildContext context) {
    // 原来按 `1100 / 700` 两个孤立阈值分三档，现改为按统一档位取值：
    // compact / medium → 200，expanded → 260，large 及以上 → 320。
    // 注意 medium(600–839) 也取 200，与原实现（< 700 取 200）基本一致。
    final r = Responsive.of(context);
    final heroHeight = r.atLeast(WindowSize.large)
        ? 320.0
        : r.atLeast(WindowSize.expanded)
            ? 260.0
            : 200.0;
    return SizedBox(
      height: heroHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => SizedBox(width: 14),
        itemBuilder: (context, index) {
          final item = items[index];
          final p = context.palette;
          return TvFocus(
            borderRadius: 22,
            onTap: () => onTap(item),
            child: SizedBox(
              width: heroHeight * 1.55,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: p.borderDefault),
                  boxShadow: [
                    BoxShadow(
                      color: p.isDark
                          ? Color(0x33000000)
                          : context.palette.textPrimary.withValues(alpha: 0.06),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NetworkCover(
                      url: item.coverUrl,
                      radius: 0,
                      icon: mediaIcon(item.type),
                    ),
                    // 底部渐变遮罩，保证文字可读
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0xCC000000)],
                          stops: [0.45, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (item.subtitle.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Positioned(
                      left: 12,
                      top: 12,
                      child: Pill(
                        label: item.levelCode,
                        color: p.brandPrimary,
                        // 封面浮标：底色必须是不透明表面色。
                        background: p.surfaceRaised.withValues(alpha: 0.92),
                        compact: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 按级别的一行电影货架。
class _FilmShelf extends StatelessWidget {
  const _FilmShelf({
    required this.title,
    required this.items,
    required this.onTap,
    required this.onOpenAll,
  });

  final String title;
  final List<ContentItem> items;
  final void Function(ContentItem) onTap;
  final VoidCallback onOpenAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 按屏幕高度分档的硬编码卡片高度：这里保留原行为不改（规则 D）。
    // 原因：它由纵向空间决定，与宽度档位无关，改成 gap 推导反而会引入新的断点。
    final height = MediaQuery.sizeOf(context).height;
    final cardHeight = height >= 800 ? 280.0 : 250.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.theaters_rounded, size: 20, color: context.palette.brandPrimary),
              const SizedBox(width: 9),
              Text(title, style: theme.textTheme.headlineSmall),
              const Spacer(),
              TextButton(onPressed: onOpenAll, child: const Text('查看全部')),
            ],
          ),
          const SizedBox(height: 10),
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
                  child: ContentGridCard(item: item, onTap: () => onTap(item)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 网格布局：级别筛选后只剩一个级别时使用。
class _FilmGrid extends StatelessWidget {
  const _FilmGrid({required this.items, required this.onTap});
  final List<ContentItem> items;
  final void Function(ContentItem) onTap;

  @override
  Widget build(BuildContext context) {
    // 列数不再自己写一套 `1500/1220/940/680` 阈值，直接用统一体系的档位列数。
    final r = Responsive.of(context);
    final columns = r.gridColumns;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        // 卡片宽高比随档位微调（细节见 Responsive.gridCardAspect），不再定死 0.74。
        childAspectRatio: r.gridCardAspect,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) =>
          ContentGridCard(item: items[index], onTap: () => onTap(items[index])),
    );
  }
}

class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.highlight = false,
  });

  final String label;
  final bool selected;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? p.brandPrimary
              : (highlight ? p.brandSubtle : p.surfacePrimary),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? p.brandPrimary : p.borderDefault,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (highlight && !selected) ...[
              Icon(Icons.star_rounded, size: 13, color: p.success),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected || highlight ? FontWeight.w800 : FontWeight.w600,
                color: selected ? p.onBrandPrimary : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
