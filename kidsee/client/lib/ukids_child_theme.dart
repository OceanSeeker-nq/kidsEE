/// 儿童模式视觉 Token —— 全部来自原版 APK 的**真机实测**。
///
/// # 两个数据来源（互相印证）
///
/// 1. **反编译布局 XML**（设计基准）
///    `archive/reverse-engineering/ukids_analysis/decoded_mobile/res/layout/`
/// 2. **真机 ADB 实测**（渲染结果）
///    设备 RMX3706，1240×2772 @560dpi，原版 v6.0.4
///    `_original_screenshots/ui-today.xml`（uiautomator dump）
///
/// 两者一致的地方直接采用；不一致的以**真机实测**为准（那才是用户看到的）。
///
/// # ⚠️ 关于「不写死尺寸」的铁律
///
/// 曾经把 `1240px ÷ 3.5 = 206.6dp` 当卡宽写进代码，这是错的。
/// 后来用两种密度交叉验证发现：
///
/// | 项目 | 560dpi | 420dpi | 是否恒定 |
/// |---|---|---|---|
/// | 卡宽绝对值 | 206.6dp | 333.7dp | ✗ |
/// | 卡宽占屏比 | 58.3% | 70.6% | ✗ |
/// | **卡宽高比** | **1.133** | **1.110** | **✓** |
///
/// 所以：
/// * **可以写死的**：宽高比、字号(sp)、间距的比例、固定小图标尺寸
/// * **绝不能写死的**：卡宽、卡高、任何与屏幕尺寸线性相关的东西
///
/// 卡宽一律 `屏宽 / 一屏露出张数`，卡高一律 `卡宽 / 宽高比`。
library;

import 'dart:ui' show Color;

/// 原版配色。每个值都对应 `colors.xml` 里的一个具名资源。
abstract final class UkidsChildColors {
  /* ---------------- 底色 / 文字 ---------------- */

  /// `@color/color_FFFBF4` —— 儿童模式全局底色。
  static const bg = Color(0xFFFFFBF4);

  /// `@color/color_231815` —— 主文字。
  static const ink = Color(0xFF231815);

  /// `@color/color_999999` —— 副标题（探索页）。
  static const inkMuted = Color(0xFF999999);

  /// `@color/white`。
  static const white = Color(0xFFFFFFFF);

  /// `@color/color_80fffcf7` —— 卡片「剧集名」的 80% 白。
  static const onCoverSecondary = Color(0xCCFFFCF7);

  /* ---------------- 卡片 ---------------- */

  /// `@color/color_f1ede5` —— 卡片阴影层。
  static const cardShadow = Color(0xFFF1EDE5);

  /// 骨架 / 占位块。
  static const shimmer = Color(0xFFF0EBE2);

  /// 骨架卡内底。
  static const cardBg = Color(0xFFF8F4ED);

  /* ---------------- 品牌色 ---------------- */

  /// `@color/color_ff5000` —— 品牌橙。
  static const brand = Color(0xFFFF5000);

  /// Tab 选中底色（`tl_indicator_color = #fff8f4ed`）。
  static const tabIndicator = Color(0xFFF8F4ED);

  /// Tab 未选中文字。
  static const tabUnselected = Color(0xFF706A6A);

  /// 兼容别名。
  static const inkSoft = tabUnselected;

  /// 完成遮罩 `#80000000`。
  static const completeMask = Color(0x80000000);

  /* ---------------- 播放器 ---------------- */

  /// 播放器进度条「已完成」段（实测 `1.jpg` 的绿色 #41E175）。
  static const progressGreen = Color(0xFF41E175);

  /// 播放器进度条「未完成」轨道（实测 `1.jpg` 的灰 #9A9A9A）。
  static const progressTrack = Color(0xFF9A9A9A);

  /// 播放器底部控制条灰色渐变背景（实测下深上浅）。
  static const playerScrimBottom = Color(0xCC3E3E3E);
}

/// 圆角。**固定值，与屏幕无关**。
abstract final class UkidsChildRadius {
  /// 卡片圆角。
  static const card = 16.0;

  /// 卡片内封面圆角。
  static const cover = 12.0;

  /// Tab 胶囊圆角（高 37.5 ÷ 2 ≈ 19，做成全圆）。
  static const pill = 19.0;

  /// 角标圆角。
  static const badge = 6.0;

  /// 通用块圆角。
  static const block = 16.0;
}

/// 固定尺寸（**与屏幕无关**，按实测 dp 写死）。
///
/// 这些是小图标、固定高度条之类，不随屏幕伸缩，可以直接写死。
abstract final class UkidsChildSize {
  /* ---------------- 顶栏 ---------------- */
  //
  // 全部来自 `_compare/对比报告.md` 的原版实测（RMX3706，屏宽 792dp）：
  //   ll_child_top_info_layout  y=0..86   高 86
  //   iv_child_avatar           51.1,23.1, 40×40
  //   ll_login_view             96.3,23.1, 82.6×40
  //   tabLayout                 270,22,    252×42
  //   search_btn                572.9,20,  46×46
  //   menu_parent_btn           666.9,20,  46×46

  /// 顶栏总高 86dp。
  static const topBarHeight = 86.0;

  /// 头像 40dp。
  static const avatar = 40.0;

  /// 头像左边距 51.1dp。
  static const avatarLeft = 51.1;

  /// 宝贝名左边距 96.3dp。
  static const nameLeft = 96.3;

  /// Level 胶囊高 15.4dp。
  static const levelBadgeHeight = 15.4;

  /// 房屋 / 奖章小图标 18dp。
  static const miniIcon = 18.0;

  /// 顶栏内内容垂直起点（Tab 胶囊 y=13.4）。
  static const topBarContentTop = 13.4;

  /// Tab 胶囊总宽 260dp（`cvChildHomeTabBg` x=266..526）。
  static const tabBarWidth = 260.0;

  /// 单个 Tab 宽 130dp（260 / 2）。
  static const tabCellWidth = 130.0;

  /// Tab 胶囊高 50dp（`cvChildHomeTabBg` y=18..68）。
  static const tabBarHeight = 50.0;

  /// Tab 胶囊内 padding 4dp。
  static const tabBarPadding = 4.0;

  /// Tab 图标 24dp。
  ///
  /// 原版 dump 里 tab_icon 的 node 边界约 36dp，但那是「图标 + 文字」
  /// 整块的包围盒；实际图标位图在 50dp 胶囊里大约只占 24dp。
  /// 此前按 36dp 渲染，图标把胶囊顶满、视觉上贴着边，还压过 16sp 文字。
  static const tabIcon = 24.0;

  /// 搜索 / 家长圆形按钮 46dp。
  static const actionIcon = 46.0;

  /// 未读点 6dp。
  static const dot = 6.0;

  /* ---------------- 标题行（实测高 21.1dp）---------------- */

  /// 标题行高 28dp。
  static const titleRowHeight = 28.0;

  /// 进度区宽 250.9dp。
  static const studyProgressWidth = 250.9;

  /// 进度条 20.9 × 4.8dp。
  static const progressBarWidth = 20.9;
  static const progressBarHeight = 4.8;

  /* ---------------- 卡片（大封面卡片，`_screenshots/1.jpg` 基准）------ */
  //
  // 原版今日页是「大封面卡片」：**图片是绝对主角**，封面铺满整卡（约 90%），
  // 标题只是一行小字在顶部，IP 名 / 剧集名作为白字压在封面底部。
  //
  // 实测（`_screenshots/1.jpg`，207dp 宽卡片）：
  //   标题行 ≈ 13.4dp（一行「成长计划 ›」）
  //   封面 ≈ 193dp（铺满剩余）
  //   卡片总高 ≈ 220dp

  /// 卡片宽度 207dp（实测）。
  static const cardWidth = 207.0;

  /// 卡片总高 191dp。
  ///
  /// 按原版真机比例定：卡片宽高比约 1.08:1（横向略宽的矩形），
  /// 以前写成 220 偏高，一屏被卡片塞满、底下没有留白。
  static const cardHeight = 191.0;

  /// 卡片下方留给投影的空白（不占卡片本体高度）。
  ///
  /// 今日卡片是「悬浮」的：卡片底下垫了一层实体边 + 一层落地柔影。
  /// 数值按阴影参数推出：offset 16 + blur 18/2 ≈ 25，取 26 留点余量。
  static const cardShadowRoom = 26.0;

  /// 标题行高 13.4dp（一行小字「成长计划 ›」）。
  static const cardTitleRowHeight = 13.4;

  /// More 图标 16dp。
  static const moreIconSize = 16.0;

  /// 标题行底到封面的间隙。
  static const cardCoverMarginTop = 6.0;

  /// 底部播放图标尺寸。
  static const cardCornerIcon = 22.0;

  /* ---------------- 探索页 ---------------- */

  /// 底部横滑菜单高 52.9dp（`child_home_bottom_menu_constraint`）。
  static const exploreBottomMenuHeight = 52.9;

  /// 货架卡片间距。
  static const shelfItemGap = 6.0;

  /// 页面左右边距 16dp（兼容旧代码）。
  static const pageMargin = 16.0;
}

/// 与**屏幕尺寸相关**的比例常量。
///
/// 这些是从真机实测反推的，换设备会自动适配。
abstract final class UkidsChildRatio {
  /// 卡片宽高比 = 宽 / 高（实测 206.6 / 182.3 = 1.133）。
  static const cardAspect = 206.6 / 182.3;

  /// 第一张卡片的左边距占屏幕宽的比例。
  ///
  /// 实测（792dp 横屏）：卡片 ShadowView x=49.4。
  ///   49.4 / 792 = 0.0624。
  static const cardRowLeft = 49.4 / 792.0;

  /// 卡片之间间距（卡间隙 10.3dp，占卡片宽的比例）。
  ///
  /// 实测：卡 1 x=49.4，卡 2 x=266.3，卡片宽 206.6。
  ///   间隙 = 266.3 - 49.4 - 206.6 = 10.3dp。
  ///   相对卡片宽：10.3 / 206.6 = 0.0498。
  static const cardGap = 10.3 / 206.6;

  /// 一屏露出约 3.7 张卡（实测：完整 3 张 + 第 4 张露 92dp）。
  ///
  /// 卡片区宽 747.7，卡片宽 206.6，间隙 10.3：
  ///   747.7 = 3 × 206.6 + 3 × 10.3 + 92（第 4 张露出部分）。
  static const cardsPerViewport = 3.7;

  /// 封面宽高比 = 宽 / 高（实测 166.6 / 84.0 = 1.984）。
  static const coverAspect = 166.6 / 84.0;
}

/// 宽高比别名（保持向后兼容）。
abstract final class UkidsChildAspect {
  /// 今日卡片宽高比（高/宽）。
  ///
  /// 原版：卡宽约 115dp，卡高铺满到屏幕底部（约 260dp）。
  ///   260 / 115 ≈ 2.26
  static const todayCard = 2.26;

  /// 封面宽高比。
  static const cover = UkidsChildRatio.coverAspect;

  /// 探索页级别卡。
  static const exploreCard = 160.0 / 170.0;

  /// 矩形内容卡。
  static const rect = UkidsChildRatio.cardAspect;

  /// 圆形内容卡。
  static const circle = 166.0 / 200.0;

  /// 级别卡别名。
  static const level = exploreCard;
}

/// 字号（sp）。**固定值，不随屏幕变**。
abstract final class UkidsChildType {
  /// 卡片标题「成长计划」18sp。
  static const cardHeader = 18.0;

  /// IP 名 14sp。
  static const cardTitle = 14.0;

  /// 剧集名 12sp。
  static const cardSubtitle = 12.0;

  /// 角标 10sp。
  static const label = 10.0;

  /// Tab 文字 16sp。
  static const tabLabel = 16.0;

  /// 宝贝名 14sp。
  static const profileName = 14.0;

  /// Level 胶囊 10sp。
  static const levelBadge = 10.0;

  /// 搜索 / 家长文字 12sp。
  static const actionLabel = 12.0;

  /// 兼容别名。
  static const title = cardHeader;
  static const caption = cardSubtitle;
}

/// 原版字体家族（从原版 APK `res/font/` 抽出，已注册到 pubspec）。
///
/// 原版 `fz_bold_typeface`（方正粗体）用于标题 / 强调字；
/// `fz_light_typeface`（方正细体）用于副标题 / 正文。
abstract final class UkidsChildFont {
  /// 方正粗体（原版 `fz_bold_typeface`）。
  static const bold = 'fz_bold';

  /// 方正细体（原版 `fz_light_typeface`）。
  static const light = 'fz_light';
}
