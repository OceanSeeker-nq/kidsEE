/// 儿童模式顶部栏 —— 按原版**真机实测**像素级还原。
///
/// 布局来源：`activity_new_children_home_layout.xml`
/// + 真机 uiautomator dump（`_compare/orig-today.xml`）
///
/// 实测（RMX3706 1240×2772 @560dpi，dp = px / 3.5）：
///
/// | 元素 | resource-id | 实测 |
/// |---|---|---|
/// | 整栏 | `ll_child_top_info_layout` | 高 **86dp** |
/// | 头像 | `iv_child_avatar` | **40×40**，x=51.1，y=23.1 |
/// | 宝贝名 | `tv_child_name` | x=96.3，高 16（14sp） |
/// | Level | `tv_child_level` | x=96.3，高 15.4（10sp） |
/// | 房屋 | `iv_child_house_img` | **18dp**，x=138.9 |
/// | 奖章 | `iv_child_medal_img` | **18dp**，x=160.9 |
/// | Tab 胶囊 | `cvChildHomeTabBg` | **260×50**，内 padding 4 |
/// | Tab 图标 | `tab_icon` | **36dp** |
/// | Tab 文字 | `tab_text` | 16sp |
/// | 搜索按钮 | `search_btn` | **46×46** + 竖排「搜索」文字 |
/// | 家长按钮 | `menu_parent_btn` | **46×46** + 竖排「家长」文字 |
///
/// **不写死的**：Tab 胶囊的位置（按剩余空间居中）、整条顶栏的高度自适应。
library;

import 'package:flutter/material.dart';

import '../models.dart';
import '../ukids_child_theme.dart';
import 'ukids_assets.dart';
import 'ukids_loading.dart';

/// 原版顶部栏总高（实测 86dp）。
const double kChildTopBarHeight = UkidsChildSize.topBarHeight;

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

  /// 点头像弹出的菜单项。
  final List<PopupMenuEntry<String>> Function(BuildContext)? menuBuilder;

  /// 头像菜单选中回调。
  final ValueChanged<String>? onAvatarMenuItem;

  @override
  Widget build(BuildContext context) {
    // 宽屏（横屏 / 平板）用 Stack 复刻原版的**绝对定位**三段式。
    // 窄屏（竖屏 390dp）放不下：左 91 + 中 252 + 右 100 = 443 > 390，
    // 会溢出 11px。窄屏改回 Row（三栏 flex）自动压缩。
    final w = MediaQuery.sizeOf(context).width;
    if (w < 600) {
      return SizedBox(
        height: UkidsChildSize.topBarHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: UkidsChildSize.topBarContentTop,
          ),
          child: Row(
            children: [
              Flexible(
                child: menuBuilder == null
                    ? _ChildIdentity(
                        profile: profile,
                        levelLabel: levelLabel,
                      )
                    : PopupMenuButton<String>(
                        tooltip: '更多',
                        offset: const Offset(0, 40),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(UkidsChildRadius.block),
                        ),
                        onSelected: onAvatarMenuItem,
                        itemBuilder: menuBuilder!,
                        child: _ChildIdentity(
                          profile: profile,
                          levelLabel: levelLabel,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: _ChildTabPill(selected: selected, onSelect: onSelect),
              ),
              const SizedBox(width: 8),
              _ChildActions(
                onSearch: onSearch,
                onParent: onParent,
                showParentDot: showParentDot,
              ),
            ],
          ),
        ),
      );
    }

    // ── 宽屏：原版三段式（实测 y=0..86）──────────────
    //   左 头像 x=51.1 y=23.1  中 Tab 胶囊 y=18..68  右 搜索/家长 y=20..66
    return SizedBox(
      height: UkidsChildSize.topBarHeight,
      child: Stack(
        children: [
          // ── 左：头像 + 姓名 + Level（绝对定位在 x=51.1）──────────
          Positioned(
            left: UkidsChildSize.avatarLeft,
            top: UkidsChildSize.topBarContentTop,
            bottom: 0,
            child: Center(
              child: menuBuilder == null
                  ? _ChildIdentity(profile: profile, levelLabel: levelLabel)
                  : PopupMenuButton<String>(
                      tooltip: '更多',
                      offset: const Offset(0, 40),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(UkidsChildRadius.block),
                      ),
                      onSelected: onAvatarMenuItem,
                      itemBuilder: menuBuilder!,
                      child: _ChildIdentity(
                        profile: profile,
                        levelLabel: levelLabel,
                      ),
                    ),
            ),
          ),

          // ── 中：Tab 胶囊（实测 y=18..68，水平居中）──────────
          // 86 高的顶栏里 50 高的胶囊要垂直居中：(86-50)/2 = 18。
          // 之前用的是 topBarContentTop(13.4)，胶囊整体偏上 4.6dp，
          // 和左边头像、右边按钮都不在一条中线上。
          Positioned(
            top: (UkidsChildSize.topBarHeight - UkidsChildSize.tabBarHeight) / 2,
            left: 0,
            right: 0,
            child: Center(
              child: _ChildTabPill(selected: selected, onSelect: onSelect),
            ),
          ),

          // ── 右：搜索 + 家长（实测 x=572.9 / 666.9，y=20）────
          Positioned(
            right: 16,
            top: UkidsChildSize.topBarContentTop,
            bottom: 0,
            child: Center(
              child: _ChildActions(
                onSearch: onSearch,
                onParent: onParent,
                showParentDot: showParentDot,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 左侧「圆形头像 + 宝贝名 + Level 胶囊 + 房屋 + 奖章」。
///
/// 原版实测（`ui-today.xml`，权威 dump）：
///   iv_child_avatar      48.0,17.1  30×30
///   tv_child_name        81.7,18.6  宝贝名
///   tv_child_level       81.7,33.4  Level 1（胶囊）
///   iv_child_house_img   113.4,32.3 13.4×13.4
///   iv_child_medal_img   130.0,32.3 13.4×13.4
///
/// 布局：头像在左；右侧上下两行——上面「宝贝名」，下面
/// 「Level 胶囊 + 房屋 + 奖章」并排。
class _ChildIdentity extends StatelessWidget {
  const _ChildIdentity({
    required this.profile,
    required this.levelLabel,
  });

  final Profile? profile;
  final String levelLabel;

  @override
  Widget build(BuildContext context) {
    final p = profile;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 圆形头像 30dp
        Container(
          width: UkidsChildSize.avatar,
          height: UkidsChildSize.avatar,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: UkidsChildColors.cardBg,
            shape: BoxShape.circle,
            border: Border.all(
              color: UkidsChildColors.white,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: p == null
              ? const Icon(
                  Icons.person_rounded,
                  size: 18,
                  color: UkidsChildColors.inkSoft,
                )
              : Text(p.avatar, style: const TextStyle(fontSize: 16)),
        ),
        const SizedBox(width: 3.7),
        // 右侧两行：宝贝名 / (Level + 房屋 + 奖章)
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              p?.name ?? '宝贝',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: UkidsChildType.profileName,
                fontWeight: FontWeight.w700,
                fontFamily: UkidsChildFont.bold,
                color: UkidsChildColors.ink,
                height: 1.0,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Level 胶囊
                Container(
                  height: UkidsChildSize.levelBadgeHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: UkidsChildColors.tabIndicator,
                    borderRadius: BorderRadius.circular(
                      UkidsChildSize.levelBadgeHeight / 2,
                    ),
                  ),
                  child: Text(
                    levelLabel.isEmpty ? 'Level 1' : levelLabel,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: UkidsChildType.levelBadge,
                      fontWeight: FontWeight.w700,
                      color: UkidsChildColors.ink,
                      height: 1.0,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // 房屋图标（原版 `iv_child_house_img` / `parent_home_top_house`）
                SizedBox(
                  width: UkidsChildSize.miniIcon,
                  height: UkidsChildSize.miniIcon,
                  child: UkidsIcon(UkidsIcons.house, size: UkidsChildSize.miniIcon),
                ),
                const SizedBox(width: 3),
                // 奖章图标（原版 `iv_child_medal_img` / `parent_home_top_medal`）
                SizedBox(
                  width: UkidsChildSize.miniIcon,
                  height: UkidsChildSize.miniIcon,
                  child: UkidsIcon(UkidsIcons.medal, size: UkidsChildSize.miniIcon),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// 居中 Tab 胶囊：195.1×37.5dp，内 padding 3.1dp。
class _ChildTabPill extends StatelessWidget {
  const _ChildTabPill({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  static const _items = [
    (UkidsIcons.tabToday, 'Today'),
    (UkidsIcons.tabVideo, '探索'),
  ];

  @override
  Widget build(BuildContext context) {
    // 实测 `cvChildHomeTabBg`：223.7 × 37.5dp，内部 padding 4dp。
    // 每个 Tab 固定 111.9dp（不是内容撑开）。
    //
    // 窄屏（< 600dp）放不下：左身份区 + 223.7 + 右按钮 > 390。
    // 按可用宽等比收缩，但不低于 70dp/Tab（否则图标 + 文字挤成一团）。
    final screenW = MediaQuery.sizeOf(context).width;
    final cellW = screenW < 600
        ? (UkidsChildSize.tabCellWidth * 0.6).clamp(70.0, 111.9)
        : UkidsChildSize.tabCellWidth;

    return Container(
      height: UkidsChildSize.tabBarHeight,
      padding: const EdgeInsets.all(UkidsChildSize.tabBarPadding),
      decoration: BoxDecoration(
        color: UkidsChildColors.white,
        borderRadius: BorderRadius.circular(UkidsChildRadius.pill),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _items.length; i++)
            SizedBox(
              width: cellW,
              child: _TabCell(
                asset: _items[i].$1,
                label: _items[i].$2,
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
    required this.asset,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String asset;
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
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? UkidsChildColors.tabIndicator : Colors.transparent,
          borderRadius: BorderRadius.circular(UkidsChildRadius.pill),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            UkidsIcon(asset, size: UkidsChildSize.tabIcon),
            const SizedBox(width: 5),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: UkidsChildType.tabLabel,
                fontWeight: FontWeight.w700,
                fontFamily: UkidsChildFont.bold,
                color: selected
                    ? UkidsChildColors.ink
                    : UkidsChildColors.tabUnselected,
                // 不写死 height: 1.0 —— 那会把文字盒压到刚好字号高，
                // 中英文基线一偏移就显得"文字吊在图标下面"，不居中。
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 右侧「搜索 + 家长」，各 34.6dp 圆按钮 + 右侧竖排文字。
///
/// 原版（`ui-today.xml`）搜索/家长**都带竖排文字**：
///   search_btn 616.9,14.9 34.6×34.6  + tv_search_text「搜索」竖排
///   menu_parent_btn 688,14.9 34.6×34.6 + tv_menu_parent_text「家长」竖排
class _ChildActions extends StatelessWidget {
  const _ChildActions({
    required this.onSearch,
    required this.onParent,
    required this.showParentDot,
  });

  final VoidCallback onSearch;
  final VoidCallback onParent;
  final bool showParentDot;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _ActionButton(
          asset: UkidsIcons.search,
          tooltip: '搜索',
          onTap: onSearch,
        ),
        const SizedBox(width: 2),
        const Text(
          '搜索',
          style: TextStyle(
            fontSize: UkidsChildType.actionLabel,
            fontWeight: FontWeight.w700,
            color: UkidsChildColors.ink,
            height: 1.0,
          ),
        ),
        const SizedBox(width: 12),
        _ActionButton(
          asset: UkidsIcons.parent,
          tooltip: '家长',
          onTap: onParent,
          showDot: showParentDot,
        ),
        const SizedBox(width: 2),
        const Text(
          '家长',
          style: TextStyle(
            fontSize: UkidsChildType.actionLabel,
            fontWeight: FontWeight.w700,
            color: UkidsChildColors.ink,
            height: 1.0,
          ),
        ),
      ],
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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: UkidsChildSize.actionIcon,
              height: UkidsChildSize.actionIcon,
              child: Stack(
                children: [
                  UkidsIcon(asset, size: UkidsChildSize.actionIcon),
                  if (showDot)
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Container(
                        width: UkidsChildSize.dot,
                        height: UkidsChildSize.dot,
                        decoration: const BoxDecoration(
                          color: UkidsChildColors.brand,
                          shape: BoxShape.circle,
                        ),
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
