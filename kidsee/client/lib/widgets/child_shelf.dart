/// 儿童模式探索页货架 —— 复刻原版小小优趣的分区货架外壳。
///
/// 原版布局：`decoded_mobile/res/layout/child_home_explore_skeleton_*_layout.xml`
///
/// 结构：
/// ```
/// [ 标题 18sp bold ]                              [ 更多 > 12sp ]
/// [ ──────────── 横滑卡片（间距 6dp + 6dp = 12dp）──────────── ]
/// ```
/// 卡片宽高比来自骨架卡的 `layout_constraintDimensionRatio`：
/// - rect    `215:200`  矩形内容卡（动画 / 电影 / 听听）
/// - circle  `166:200`  圆形内容卡（儿歌）
/// - level   `160:170`  级别卡
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';

/// 货架卡片形态。
enum ChildShelfShape { rect, circle, level }

class ChildShelf extends StatelessWidget {
  const ChildShelf({
    super.key,
    required this.title,
    required this.items,
    required this.onTapItem,
    this.onOpenAll,
    this.shape = ChildShelfShape.rect,
    this.headerExtra,
    this.emptyHint = '这里还没有内容',
  });

  final String title;
  final List<ContentItem> items;
  final void Function(ContentItem) onTapItem;
  final VoidCallback? onOpenAll;
  final ChildShelfShape shape;

  /// 标题行下方额外内容（如听听场景胶囊）。
  final Widget? headerExtra;
  final String emptyHint;

  double get _aspect => switch (shape) {
    ChildShelfShape.rect => UkidsChildAspect.rect,
    ChildShelfShape.circle => UkidsChildAspect.circle,
    ChildShelfShape.level => UkidsChildAspect.level,
  };

  @override
  Widget build(BuildContext context) {
    // 卡片宽度按屏宽给一个稳定的量，高度由原版宽高比反推。
    final screenW = MediaQuery.sizeOf(context).width;
    final cardW = shape == ChildShelfShape.circle
        ? (screenW * 0.30).clamp(104.0, 150.0)
        : (screenW * 0.38).clamp(132.0, 190.0);
    final cardH = cardW / _aspect;

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── 标题行 ──────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: UkidsChildSize.pageMargin,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: UkidsChildType.title,
                      fontWeight: FontWeight.w700,
                      color: UkidsChildColors.ink,
                    ),
                  ),
                ),
                if (onOpenAll != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenAll,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '更多',
                            style: TextStyle(
                              fontSize: UkidsChildType.caption,
                              color: UkidsChildColors.inkSoft,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: UkidsChildColors.inkSoft,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (headerExtra != null) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: UkidsChildSize.pageMargin,
              ),
              child: headerExtra!,
            ),
          ],
          const SizedBox(height: 10),

          // ── 横滑卡片 ────────────────────────────────────────
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: UkidsChildSize.pageMargin,
              ),
              child: Container(
                height: 76,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: UkidsChildColors.cardBg,
                  borderRadius: BorderRadius.circular(UkidsChildRadius.block),
                ),
                child: Text(
                  emptyHint,
                  style: const TextStyle(
                    fontSize: UkidsChildType.caption,
                    color: UkidsChildColors.inkSoft,
                  ),
                ),
              ),
            )
          else
            SizedBox(
              height: cardH,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: UkidsChildSize.pageMargin,
                ),
                itemCount: items.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(width: UkidsChildSize.shelfItemGap * 2),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return SizedBox(
                    width: cardW,
                    child: ChildShelfCard(
                      item: item,
                      shape: shape,
                      onTap: () => onTapItem(item),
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

/// 货架单卡：封面 + 标题，白底卡片、圆角 12。
class ChildShelfCard extends StatelessWidget {
  const ChildShelfCard({
    super.key,
    required this.item,
    required this.shape,
    required this.onTap,
  });

  final ContentItem item;
  final ChildShelfShape shape;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final circle = shape == ChildShelfShape.circle;
    return Material(
      color: UkidsChildColors.white,
      borderRadius: BorderRadius.circular(UkidsChildRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  circle ? 14 : 0,
                  circle ? 14 : 0,
                  circle ? 14 : 0,
                  0,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    circle ? UkidsChildRadius.block : UkidsChildRadius.card,
                  ),
                  child: _Cover(item: item, circle: circle),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: UkidsChildColors.ink,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.item, required this.circle});

  final ContentItem item;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: UkidsChildColors.shimmer,
      alignment: Alignment.center,
      child: Icon(
        circle ? Icons.music_note_rounded : Icons.play_circle_outline_rounded,
        size: 28,
        color: UkidsChildColors.inkSoft,
      ),
    );
    if (item.coverUrl.isEmpty) {
      return circle
          ? ClipOval(child: AspectRatio(aspectRatio: 1, child: placeholder))
          : placeholder;
    }
    final img = Image.network(
      item.coverUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => placeholder,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : placeholder,
    );
    return circle
        ? ClipOval(child: AspectRatio(aspectRatio: 1, child: img))
        : img;
  }
}
