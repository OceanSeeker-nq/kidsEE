/// 探索页 —— 按原版**真机实测**像素级还原。
///
/// 布局来源：`fragment_child_home_explore_layout.xml`
/// + 真机 uiautomator dump（`_original_screenshots/ui-explore.xml`）
///
/// # 真实结构（和之前做错的完全不同）
///
/// 原版是**左右两栏并排**，不是上下两行：
///
/// ```
/// ┌──────────────────────────┬─────────────────────────┐
/// │ 为你推荐                  │ 英文分级动画        ›    │
/// │ ┌──────────────────────┐ │ ┌────┐ ┌────┐ ┌────┐    │
/// │ │                      │ │ │    │ │    │ │    │    │
/// │ │     大卡（ViewPager） │ │ └────┘ └────┘ └────┘    │
/// │ │                      │ │  标题    标题            │
/// │ └──────────────────────┘ │                         │
/// │        ● ○ ○             │                         │
/// └──────────────────────────┴─────────────────────────┘
///        ┌───────────────────────────────┐
///        │ 动画 电影 熏听 播单 成长 拓展  │  ← 底部横滑菜单
///        └───────────────────────────────┘
/// ```
///
/// # 实测尺寸（RMX3706 1240×2772 @560dpi，屏宽 792dp）
///
/// | 元素 | 实测 |
/// |---|---|
/// | 行1 标题「为你推荐」 | x=51.1，高 28dp |
/// | 行1 大卡 | **330.6 × 179.1dp**，封面占上部 |
/// | 行1 大卡标题 | 14sp，x 内缩 16dp |
/// | 行1 大卡副标题 | 12sp |
/// | 行1 右侧图标 | 36×36dp |
/// | 行1 dot 指示器 | 28.6 × 5.1dp |
/// | 行2 标题「英文分级动画」 | x=416，高 28dp |
/// | 行2 More 图标 | 16×16dp |
/// | 行2 小卡封面 | **104.3 × 104.3dp**（正方形） |
/// | 行2 「独播」角标 | 28 × 15.4dp |
/// | 行2 小卡标题 | 14sp，宽 166dp |
/// | 底部菜单 | 高 **52.9dp**，图标 30.8dp，文字 11.7dp |
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';
import 'ukids_assets.dart';
import 'ukids_loading.dart';

/// 探索页主体：左右两栏 + 底部菜单。
class ChildExploreLayout extends StatelessWidget {
  const ChildExploreLayout({
    super.key,
    required this.recommended,
    required this.levelItems,
    required this.collections,
    required this.onTapItem,
    required this.onOpenAll,
    required this.onTapMenu,
  });

  /// 「为你推荐」（大卡轮播）。
  final List<ContentItem> recommended;

  /// 「英文分级动画」（小卡横排）。
  final List<ContentItem> levelItems;

  /// 主题合集（若有，作为第三行）。
  final List<CollectionSummary> collections;

  final void Function(ContentItem) onTapItem;
  final void Function(String form, String title) onOpenAll;
  final void Function(String key) onTapMenu;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // ── 内容区：左右两栏 ────────────────────────────────
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左：为你推荐（大卡轮播）
              Expanded(
                flex: 5,
                child: _RecommendColumn(
                  items: recommended,
                  onTap: onTapItem,
                ),
              ),
              const SizedBox(width: 12),
              // 右：英文分级动画（小卡横排）
              Expanded(
                flex: 6,
                child: _LevelColumn(
                  items: levelItems,
                  onTap: onTapItem,
                  onMore: () => onOpenAll('video', '英文分级动画'),
                ),
              ),
            ],
          ),
        ),
        // ── 底部横滑菜单 ──────────────────────────────────
        ChildExploreBottomMenu(onTap: onTapMenu),
      ],
    );
  }
}

/// 左栏「为你推荐」：一屏一张大卡 + 圆点指示器。
class _RecommendColumn extends StatefulWidget {
  const _RecommendColumn({required this.items, required this.onTap});

  final List<ContentItem> items;
  final void Function(ContentItem) onTap;

  @override
  State<_RecommendColumn> createState() => _RecommendColumnState();
}

class _RecommendColumnState extends State<_RecommendColumn> {
  final _controller = PageController(viewportFraction: 0.92);
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题「为你推荐」，高 28dp
        const SizedBox(
          height: 28,
          child: Padding(
            padding: EdgeInsets.only(left: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '为你推荐',
                style: TextStyle(
                  fontSize: UkidsChildType.cardTitle,
                  fontWeight: FontWeight.w700,
                  fontFamily: UkidsChildFont.bold,
                  color: UkidsChildColors.ink,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
        // 大卡轮播
        Expanded(
          child: PageView.builder(
            controller: _controller,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, index) {
              final item = widget.items[index];
              return _RecommendCard(
                item: item,
                onTap: () => widget.onTap(item),
              );
            },
          ),
        ),
        // 圆点指示器 28.6×5.1dp
        SizedBox(
          height: 16,
          child: Center(
            child: _Dots(
              count: widget.items.length,
              current: _page,
            ),
          ),
        ),
      ],
    );
  }
}

/// 推荐大卡（原版 `itemChildExploreForYouCardShadowView`）。
class _RecommendCard extends StatelessWidget {
  const _RecommendCard({required this.item, required this.onTap});

  final ContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: DecoratedBox(
        // 阴影层：底部多露约 8dp
        decoration: BoxDecoration(
          color: UkidsChildColors.cardShadow,
          borderRadius: BorderRadius.circular(UkidsChildRadius.card),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: UkidsChildColors.white,
            borderRadius: BorderRadius.circular(UkidsChildRadius.card),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: LayoutBuilder(
                builder: (context, c) {
                  // 文字区固定在底部（实测高 60dp）
                  const textH = 60.0;
                  return Stack(
                    children: [
                      // 封面铺满整卡，文字压在上面
                      Positioned.fill(
                        child: _CoverImage(item: item),
                      ),
                      // 底部渐变，保证白字可读
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: textH + 24,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x00000000),
                                Color(0x99000000),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // 文字区
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 8,
                        height: textH,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: UkidsChildType.cardTitle,
                                      fontWeight: FontWeight.w700,
                                      color: UkidsChildColors.white,
                                      height: 1.0,
                                    ),
                                  ),
                                  Text(
                                    _subtitleOf(item),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: UkidsChildType.cardSubtitle,
                                      color: UkidsChildColors.onCoverSecondary,
                                      height: 1.0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // 右侧 36×36 图标
                            SizedBox(
                              width: 36,
                              height: 36,
                              child: Icon(
                                Icons.play_circle_fill_rounded,
                                size: 30,
                                color: UkidsChildColors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 圆点指示器。
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.current});

  final int count;
  final int current;

  @override
  Widget build(BuildContext context) {
    final shown = count > 5 ? 5 : count;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < shown; i++)
          Container(
            width: i == current ? 10 : 5,
            height: 5,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: i == current
                  ? UkidsChildColors.brand
                  : UkidsChildColors.cardShadow,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }
}

/// 右栏「英文分级动画」：标题 + More + 小卡横排。
class _LevelColumn extends StatelessWidget {
  const _LevelColumn({
    required this.items,
    required this.onTap,
    required this.onMore,
  });

  final List<ContentItem> items;
  final void Function(ContentItem) onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题行：高 28dp，文字 + More 16dp
        SizedBox(
          height: 28,
          child: Row(
            children: [
              const Text(
                '英文分级动画',
                style: TextStyle(
                  fontSize: UkidsChildType.cardTitle,
                  fontWeight: FontWeight.w700,
                  fontFamily: UkidsChildFont.bold,
                  color: UkidsChildColors.ink,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                onTap: onMore,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox(
                  width: 16,
                  height: 16,
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: UkidsChildColors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
        // 小卡横排
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.zero,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = items[index];
              return _LevelCard(
                item: item,
                onTap: () => onTap(item),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 分级小卡（原版 `item_child_home_explore_level_anim_item_layout`）。
///
/// 实测（`_orig_explore.xml`）：
///   文字区 itemChildExploreAnimContentLayout 154.6×37.1
///   封面 itemChildExploreAnimCoverUrl 82.6×82.6（左右居中，内缩 36dp）
///   「独播」角标 itemChildExploreAnimLabelTag 28×15.4
class _LevelCard extends StatelessWidget {
  const _LevelCard({required this.item, required this.onTap});

  final ContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 155,
      child: Material(
        color: UkidsChildColors.white,
        borderRadius: BorderRadius.circular(UkidsChildRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 封面：正方形 82.6dp，左右内缩 36dp（实测居中）。
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 8, 36, 0),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(UkidsChildRadius.block),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _CoverImage(item: item, circle: false),
                        // 「独播」角标
                        if (item.featured)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: UkidsChildColors.brand,
                                borderRadius: BorderRadius.circular(
                                  UkidsChildRadius.badge,
                                ),
                              ),
                              child: const Text(
                                '独播',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: UkidsChildColors.white,
                                  height: 1.0,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // 文字区：高 37.1dp
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 4,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: UkidsChildType.cardTitle,
                          fontWeight: FontWeight.w600,
                          color: UkidsChildColors.ink,
                          height: 1.0,
                        ),
                      ),
                      Text(
                        _subtitleOf(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: UkidsChildType.cardSubtitle,
                          color: UkidsChildColors.inkMuted,
                          height: 1.0,
                        ),
                      ),
                    ],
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

/// 探索页底部横滑菜单（原版 `child_home_bottom_menu_constraint`）。
///
/// 实测：高 52.9dp，图标 30.8dp，文字 11.7dp。
class ChildExploreBottomMenu extends StatelessWidget {
  const ChildExploreBottomMenu({super.key, required this.onTap});

  final void Function(String key) onTap;

  static const _items = [
    (UkidsIcons.tabVideo, '动画', 'video'),
    (UkidsIcons.tabEnglish, '电影', 'film'),
    (UkidsIcons.planAudio, '熏听', 'audio'),
    (UkidsIcons.planHistory, '播单', 'playlist'),
    (UkidsIcons.wordCard, '成长计划', 'plan'),
    (UkidsIcons.tabCustom, '拓展', 'expand'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: UkidsChildSize.exploreBottomMenuHeight + 5,
      child: Center(
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          shrinkWrap: true,
          itemCount: _items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final (icon, label, key) = _items[index];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(key),
              child: SizedBox(
                width: 56,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    UkidsIcon(icon, size: 30.8),
                    const SizedBox(height: 1),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.7,
                        color: UkidsChildColors.tabUnselected,
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 封面图。
class _CoverImage extends StatelessWidget {
  const _CoverImage({required this.item, this.circle = false});

  final ContentItem item;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    if (item.coverUrl.isEmpty) return _placeholder();
    return Image.network(
      item.coverUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _placeholder(),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : _placeholder(),
    );
  }

  Widget _placeholder() {
    return Container(
      color: UkidsChildColors.cardBg,
      alignment: Alignment.center,
      child: Icon(
        circle ? Icons.music_note_rounded : Icons.play_circle_outline_rounded,
        size: 28,
        color: UkidsChildColors.ink.withValues(alpha: 0.25),
      ),
    );
  }
}

String _subtitleOf(ContentItem item) {
  if (item.subtitle.isNotEmpty) return item.subtitle;
  if (item.category.isNotEmpty) return item.category;
  return '';
}
