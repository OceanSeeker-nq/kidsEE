/// 儿童模式顶部栏 —— 一比一复刻原版小小优趣。
///
/// 原版布局：`decoded_mobile/res/layout/activity_new_children_home_layout.xml`
///
/// 结构（横向三段，垂直居中对齐）：
/// ```
/// [ 头像40dp + 姓名14sp bold + Level 10sp ]   [ 白色胶囊 260×50 r31 ]   [ 搜索46dp + 家长46dp + 橙点 ]
/// ```
/// 左右外边距：头像侧 `sw_60dp`，家长按钮侧 `sw_60dp`；
/// 胶囊上下外边距各 18dp，所以整条高度 = 18 + 50 + 18 = 86dp。
library;

import 'package:flutter/material.dart';

import '../ukids_child_theme.dart';
import '../models.dart';
import 'ukids_assets.dart';
import 'ukids_loading.dart';

/// 原版顶部栏的总高度 = 18 + 50 + 18 = 86dp。
const double kChildTopBarHeight = 86;

class ChildHomeTopBar extends StatelessWidget {
  const ChildHomeTopBar({
    super.key,
    required this.profile,
    required this.levelLabel,
    required this.selected,
    required this.onSelect,
    required this.onSearch,
    required this.onParent,
    this.showParentDot = false,
    this.menuBuilder,
    this.onAvatarMenuItem,
  });

  final Profile? profile;
  final String levelLabel;
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onSearch;
  final VoidCallback onParent;
  final bool showParentDot;

  /// 点头像弹出的菜单项（词句库 / 成长 / 我的 / 切换孩子）。
  final List<PopupMenuEntry<String>> Function(BuildContext)? menuBuilder;

  /// 头像菜单选中回调。
  final ValueChanged<String>? onAvatarMenuItem;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    // < 420dp：隐藏「搜索 / 家长」文字、只留图标。
    final compact = screenW < 420;
    // 原版顶栏是「绝对定位」三段：胶囊脱离文档流、水平居中，
    // 头像从左侧、搜索/家长从右侧向中间靠。用 Stack 才能复刻这个层级，
    // 且窄屏时胶囊不会被左右两侧挤爆。
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: UkidsChildSize.pageMargin,
        vertical: UkidsChildSize.topBarMarginV,
      ),
      child: SizedBox(
        height: UkidsChildSize.tabBarHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // ── 中：白色胶囊 Tab（绝对居中）──────────────────────
            _ChildTabPill(selected: selected, onSelect: onSelect),
            // ── 左：头像 + 姓名 + Level（靠左）──────────────
            Align(
              alignment: Alignment.centerLeft,
              child: menuBuilder == null
                  ? _ChildIdentity(
                      profile: profile,
                      levelLabel: levelLabel,
                      showName: !compact,
                    )
                  : PopupMenuButton<String>(
                      tooltip: '更多',
                      offset: const Offset(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          UkidsChildRadius.block,
                        ),
                      ),
                      onSelected: onAvatarMenuItem,
                      itemBuilder: menuBuilder!,
                      child: _ChildIdentity(
                        profile: profile,
                        levelLabel: levelLabel,
                        showName: !compact,
                      ),
                    ),
            ),
            // ── 右：搜索 + 家长（靠右）──────────────────────
            Align(
              alignment: Alignment.centerRight,
              child: _ChildActions(
                compact: compact,
                onSearch: onSearch,
                onParent: onParent,
                showParentDot: showParentDot,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 左侧「头像 40dp + 宝贝名 14sp bold + Level 胶囊 10sp」。
class _ChildIdentity extends StatelessWidget {
  const _ChildIdentity({
    required this.profile,
    required this.levelLabel,
    required this.showName,
  });

  final Profile? profile;
  final String levelLabel;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: UkidsChildSize.avatar,
          height: UkidsChildSize.avatar,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // 原版 `ic_not_login_default_avatar_img` 是浅色圆底。
            color: UkidsChildColors.cardBg,
            shape: BoxShape.circle,
            border: Border.all(color: UkidsChildColors.shimmer),
          ),
          child: p == null
              ? const Icon(
                  Icons.person_rounded,
                  size: 22,
                  color: UkidsChildColors.inkSoft,
                )
              : Text(p.avatar, style: const TextStyle(fontSize: 22)),
        ),
        if (showName) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p?.name ?? '宝贝',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: UkidsChildType.profileName,
                    fontWeight: FontWeight.w700,
                    color: UkidsChildColors.ink,
                    height: 1.2,
                  ),
                ),
                if (levelLabel.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  // 原版 `tv_child_level`：白字 10sp bold，
                  // padding H5/V2，背景是深色胶囊（`color_231815`）。
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: UkidsChildColors.ink,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      levelLabel,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: UkidsChildType.levelBadge,
                        fontWeight: FontWeight.w700,
                        color: UkidsChildColors.white,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 居中白色胶囊 Tab：260×50，圆角 31，内部 padding 4。
class _ChildTabPill extends StatelessWidget {
  const _ChildTabPill({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  static const _items = [
    (Icons.wb_sunny_outlined, Icons.wb_sunny_rounded, '今日'),
    (Icons.explore_outlined, Icons.explore_rounded, '探索'),
  ];

  @override
  Widget build(BuildContext context) {
    // 原版理想宽度 260dp（底部 Tab 胶囊）；顶栏居中位与左右共用一条，
    // 按可用宽收缩，避免与两侧元素重叠。
    final screenW = MediaQuery.sizeOf(context).width;
    // 左右各留：头像 40 + 间距 12（窄屏无姓名），右 2×46=92 + 8。
    final sideReserved = 40.0 + 12.0 + 92.0 + 8.0;
    final reserved = UkidsChildSize.pageMargin * 2 + sideReserved + 16;
    final ideal = UkidsChildSize.tabBarWidth;
    final width = (screenW - reserved).clamp(120.0, ideal);
    return Container(
      width: width,
      height: UkidsChildSize.tabBarHeight,
      padding: const EdgeInsets.all(UkidsChildSize.tabBarPadding),
      decoration: BoxDecoration(
        color: UkidsChildColors.white,
        borderRadius: BorderRadius.circular(UkidsChildRadius.pill),
        // 原版 `cardElevation=0.5`。
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 6,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        children: [
          for (var i = 0; i < _items.length; i++)
            Expanded(
              child: _TabCell(
                icon: selected == i ? _items[i].$2 : _items[i].$1,
                label: _items[i].$3,
                selected: selected == i,
                onTap: () => onSelect(i),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabCell extends StatelessWidget {
  const _TabCell({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          // 原版 `tl_indicator_color = #FFF8F4ED`。
          color: selected ? UkidsChildColors.tabIndicator : Colors.transparent,
          borderRadius: BorderRadius.circular(UkidsChildRadius.pill),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              // 原版 `tl_icon_size = 36sp`，胶囊只有 42dp 内容高，
              // 36dp 图标会撑爆，故按可用高度收敛到 22dp 并保持视觉权重。
              size: 22,
              color: selected ? UkidsChildColors.ink : UkidsChildColors.inkSoft,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: UkidsChildType.tabLabel,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? UkidsChildColors.ink
                      : UkidsChildColors.inkSoft,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 右侧「搜索 + 家长」两个 46dp 圆形按钮，各自带 12sp 说明文字。
class _ChildActions extends StatelessWidget {
  const _ChildActions({
    required this.compact,
    required this.onSearch,
    required this.onParent,
    required this.showParentDot,
  });

  final bool compact;
  final VoidCallback onSearch;
  final VoidCallback onParent;
  final bool showParentDot;

  @override
  Widget build(BuildContext context) {
    // 两个 46dp 按钮 + 8dp 间距 = 100dp，是最低需求。
    // 文字标签只在真正有富余宽度时才显示，否则会把 Row 撑溢出。
    // （原版手机宽度下「搜索 / 家长」文字与图标是各占一列的，
    //   我们的胶囊 Tab 固定占中间，因此按可用宽退到纯图标。）
    return LayoutBuilder(
      builder: (context, c) {
        // 两个按钮 = 92dp。放不下就只保留两个按钮并压缩间距，
        // 优先保证「搜索 / 家长」两个核心入口不消失。
        final showLabels = !compact && c.maxWidth >= 200;
        final gap = c.maxWidth >= 104 ? 8.0 : 0.0;
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (showLabels) ...[
              _ActionLabel(label: '搜索'),
              const SizedBox(width: 4),
            ],
            _ActionButton(
              asset: UkidsIcons.search,
              onTap: onSearch,
              tooltip: '搜索',
            ),
            SizedBox(width: gap),
            if (showLabels) ...[
              _ActionLabel(label: '家长'),
              const SizedBox(width: 4),
            ],
            _ActionButton(
              asset: UkidsIcons.parent,
              onTap: onParent,
              tooltip: '家长',
              showDot: showParentDot,
            ),
          ],
        );
      },
    );
  }
}

class _ActionLabel extends StatelessWidget {
  const _ActionLabel({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        fontSize: UkidsChildType.caption,
        color: UkidsChildColors.inkSoft,
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.asset,
    required this.onTap,
    required this.tooltip,
    this.showDot = false,
  });

  /// 原版 PNG 素材。
  final String asset;
  final VoidCallback onTap;
  final String tooltip;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: UkidsChildSize.actionIcon,
          height: UkidsChildSize.actionIcon,
          child: Stack(
            children: [
              Center(
                child: UkidsIcon(asset, size: 36),
              ),
              if (showDot)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    width: UkidsChildSize.dot,
                    height: UkidsChildSize.dot,
                    decoration: const BoxDecoration(
                      // 原版 `corners_bg_180_ff500`，6dp 橙点。
                      color: UkidsChildColors.brand,
                      shape: BoxShape.circle,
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
