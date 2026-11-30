/// 儿童模式视觉 Token —— 一比一取自原版小小优趣 APK 的解码资源。
///
/// **数据来源（每一个值都可溯源）**：
/// ```
/// archive/reverse-engineering/ukids_analysis/decoded_mobile/res/
///   values/colors.xml
///   values/dimens.xml
///   layout/activity_new_children_home_layout.xml      ← 顶部栏
///   layout/fragment_child_home_today_layout.xml       ← 今日页骨架
///   layout/fragment_child_home_explore_layout.xml     ← 探索页骨架
///   layout/item_child_home_today_item_layout.xml      ← 今日卡片（关键！）
///   layout/item_child_home_explore_level_anim_item_layout.xml
///   layout/child_home_tab_horizontal_item.xml         ← Tab 单项
/// ```
///
/// 注意：这一层**只服务于儿童模式**。家长模式继续用 [ThemePalette]
/// （Warm Minimal），两者互不影响。
library;

import 'dart:ui' show Color;

/// 原版配色。每个值都对应 `colors.xml` 里的一个具名资源。
abstract final class UkidsChildColors {
  /* ---------------- 底色 / 文字 ---------------- */

  /// `@color/color_FFFBF4` —— 儿童模式全局底色。
  static const bg = Color(0xFFFFFBF4);

  /// `@color/color_231815` —— 主文字（探索页标题用它）。
  static const ink = Color(0xFF231815);

  /// `@color/color_999999` —— 探索页副标题。
  static const inkMuted = Color(0xFF999999);

  /// `@color/white`。
  static const white = Color(0xFFFFFFFF);

  /// `@color/color_80fffcf7` —— 今日卡片「剧集名」的 80% 白。
  static const onCoverSecondary = Color(0xCCFFFCF7);

  /* ---------------- 卡片 ---------------- */

  /// `@color/color_f1ede5` —— 今日卡片的**阴影层**底色（比卡片本体大一圈）。
  static const cardShadow = Color(0xFFF1EDE5);

  /// 骨架 / 占位块（`shimmer_bg_*_f0ebe2_radius`）。
  static const shimmer = Color(0xFFF0EBE2);

  /// 骨架卡内底。
  static const cardBg = Color(0xFFF8F4ED);

  /* ---------------- 品牌色 ---------------- */

  /// `@color/color_ff5000` —— 品牌橙（角标底色）。
  static const brand = Color(0xFFFF5000);

  /// Tab 选中指示器（`app:tl_indicator_color="#fff8f4ed"`）。
  static const tabIndicator = Color(0xFFF8F4ED);

  /// Tab 未选中文字。
  static const tabUnselected = Color(0xFF706A6A);

  /// 兼容别名：次级文字（旧代码用的名字）。
  static const inkSoft = tabUnselected;

  /// 完成遮罩 `#80000000`。
  static const completeMask = Color(0x80000000);
}

/// 原版圆角。全部来自布局 XML 的 `cardCornerRadius` / `cornerAll`。
abstract final class UkidsChildRadius {
  /// `app:cardCornerRadius="16.0dip"` —— 今日卡片（阴影层 + 本体都是 16）。
  static const card = 16.0;

  /// `app:cardCornerRadius="12.0dip"` —— 卡片内的封面。
  static const cover = 12.0;

  /// `app:cardCornerRadius="31.0dip"` —— 顶部 Tab 胶囊。
  static const pill = 31.0;

  /// `corners_bg_6_ff5000` —— 角标圆角 6。
  static const badge = 6.0;

  /// 兼容别名：通用块状圆角（骨架卡 `shimmer_bg_16_*`）。
  static const block = 16.0;
}

/// 原版尺寸。全部来自 `values/dimens.xml` 与布局 dp 值。
abstract final class UkidsChildSize {
  /* ---------------- 顶部栏（activity_new_children_home_layout）------- */

  /// `cvChildHomeTabBg` 高 50dp。
  static const topBarHeight = 50.0;

  /// 兼容别名：胶囊 Tab 自身高度。
  static const tabBarHeight = topBarHeight;

  /// 货架卡片间距（原版是 6dp + 6dp = 12dp）。
  static const shelfItemGap = 6.0;

  /// `cvChildHomeTabBg` 宽 260dp。
  static const tabBarWidth = 260.0;

  /// 顶部栏上下外边距各 18dp。
  static const topBarMarginV = 18.0;

  /// 头像 40dp。
  static const avatar = 40.0;

  /// 搜索 / 家长按钮 46dp。
  static const actionIcon = 46.0;

  /// Tab 胶囊内部 padding 4dp。
  static const tabBarPadding = 4.0;

  /// 未读点 6dp。
  static const dot = 6.0;

  /* ---------------- Tab 单项（child_home_tab_horizontal_item）------- */

  /// `tab_icon` 36dp。
  static const tabIcon = 36.0;

  /// 图标左边距 21dp、右边距 2dp。
  static const tabIconMarginLeft = 21.0;
  static const tabIconMarginRight = 2.0;

  /* ---------------- 今日卡片（item_child_home_today_item_layout）---- */

  /// 卡片阴影层「露出来」的宽度：本体左右各内缩 10dp（本体是 fill，阴影层给它垫背）。
  /// XML 里本体 `layout_marginBottom="10.0dip"`，即底部露出 10dp 阴影边。
  static const cardShadowReveal = 10.0;

  /// 卡片内容左右边距 20dp。
  static const cardPaddingH = 20.0;

  /// 标题上边距 16dp（`parent_space_16dp`）。
  static const cardTitleMarginTop = 16.0;

  /// 封面上下外边距 8dp。
  static const cardCoverMarginV = 8.0;

  /// 封面圆角 12 已移至 [UkidsChildRadius.cover]。

  /// 内容区下边距 8dp。
  static const cardContentMarginBottom = 8.0;

  /// 页面左右外边距 16dp（原版卡片列表的 padding）。
  static const pageMargin = 16.0;

  /// 标题右侧 more 图标 16dp（`parent_space_16dp`）。
  static const moreIconSize = 16.0;

  /// 完成角标 24dp（`sw_24dp`）。
  static const completeIcon = 24.0;

  /* ---------------- 探索卡片（item_child_home_explore_level_anim_item） */

  /// 封面左右内缩 36dp（`child_home_horizontal_36`）。
  static const exploreCoverInset = 36.0;

  /// 封面下内容区上边距 10dp。
  static const exploreContentMarginTop = 10.0;

  /// 探索卡上下外边距 8 / 10dp。
  static const exploreMarginTop = 8.0;
  static const exploreMarginBottom = 10.0;

  /* ---------------- 探索页底部横滑菜单 -------------------------- */

  /// `sw_48dp` —— 底部菜单背景高 48dp。
  static const exploreBottomMenuHeight = 48.0;

  /// 两个 RecyclerView 的外边距。
  static const todayListMarginBottom = 40.0;
}

/// 原版卡片宽高比（取自 `layout_constraintDimensionRatio`）。
abstract final class UkidsChildAspect {
  /// `W,215:200` —— 今日卡片。
  static const todayCard = 215.0 / 200.0;

  /// `W,160:170` —— 探索页级别卡。
  static const exploreCard = 160.0 / 170.0;

  /// `W,215:200` —— 探索页矩形卡（与今日卡同）。
  static const exploreRect = 215.0 / 200.0;

  /// 兼容别名：矩形内容卡。
  static const rect = exploreRect;

  /// 兼容别名：圆形内容卡 `W,166:200`。
  static const circle = 166.0 / 200.0;

  /// 兼容别名：探索页级别卡。
  static const level = exploreCard;
}

/// 原版字号（`values/dimens.xml`）。
abstract final class UkidsChildType {
  /// `child_home_text_size` = 18sp —— 今日卡片「成长计划」标题。
  static const cardHeader = 18.0;

  /// 兼容别名：页面 / 货架大标题（旧代码叫 `title`）。
  static const title = cardHeader;

  /// 兼容别名：次级说明 12sp（旧代码叫 `caption`）。
  static const caption = cardSubtitle;

  /// `child_home_text_title_size` = 14sp —— IP 名 / 探索卡标题。
  static const cardTitle = 14.0;

  /// `child_home_text_sub_title_size` = 12sp —— 剧集名 / 探索卡副标题。
  static const cardSubtitle = 12.0;

  /// `child_home_text_label` = 10sp —— 角标。
  static const label = 10.0;

  /// `sw_16sp` = 16sp —— Tab 文字。
  static const tabLabel = 16.0;

  /// `parent_space_16dp` 语境下的「宝贝名」14sp。
  static const profileName = 14.0;

  /// `Level X` 胶囊 10sp。
  static const levelBadge = 10.0;

  /// 搜索 / 家长文字 12sp。
  static const actionLabel = 12.0;
}
