/// 全应用统一的自适应体系。
///
/// ## 为什么要有这个文件
///
/// 之前每个页面各自写 `width >= 900 ? 34 : 18`、`width >= 1060 ? ... : ...`，
/// 全项目散落了 21 个不同阈值、65 处判断，其中
/// `980 / 1000 / 1020 / 1040 / 1060` 挤在 80dp 的区间里。
/// 后果是同一台设备横竖屏切换、或换一台差 20dp 的手机，
/// 不同页面会在**不同时刻**跳变，整体观感就不一致。
///
/// 这里按 Material 3 的 window size class 收成 **5 档**，
/// 全应用只认这 5 个名字，不再出现魔法数字。
///
/// ## 分档标准（Material 3）
///
/// | 档位 | 逻辑宽度 | 典型设备 |
/// | --- | --- | --- |
/// | compact   | < 600  | 手机竖屏 |
/// | medium    | 600–839 | 手机横屏 / 折叠屏展开 |
/// | expanded  | 840–1199 | 小平板竖屏 |
/// | large     | 1200–1599 | 平板横屏 / 桌面窗口 |
/// | xlarge    | ≥ 1600 | 大桌面 / TV |
///
/// 注意：**判断一律用逻辑像素（dp）**，不碰物理分辨率。
/// 1240×2772@451dpi 的真我 GT Neo5 逻辑宽约 440dp，落在 compact；
/// 1080×2400@420dpi 约 411dp，也在 compact —— 两者同档，
/// 视觉差异应该只有字号渲染的细微差别，不该出现布局跳变。
library;

import 'package:flutter/widgets.dart';

/// 窗口宽度档位。
enum WindowSize {
  /// < 600dp：手机竖屏。单列、底栏导航。
  compact,

  /// 600–839dp：手机横屏、折叠屏展开。仍单列，但可并排小卡片。
  medium,

  /// 840–1199dp：小平板竖屏。两栏（列表 + 详情）开始有意义。
  expanded,

  /// 1200–1599dp：平板横屏 / 桌面。侧边导航栏 + 多列内容。
  large,

  /// ≥ 1600dp：大桌面 / TV。内容需要限制最大宽度，否则一行太长读不动。
  xlarge,
}

/// 全局断点常量。
///
/// 只有这里允许出现数字，其他文件一律用 [WindowSize] 判断。
class Breakpoints {
  const Breakpoints._();

  static const double compact = 600;
  static const double medium = 840;
  static const double expanded = 1200;
  static const double large = 1600;
}

/// 把 [BuildContext] 的屏幕宽度映射成 [WindowSize]。
///
/// 用 `MediaQuery.sizeOf` 而不是 `MediaQuery.of`：前者只在**宽高真的变了**
/// 时才触发重建，后者任何 MediaQueryData 变化（键盘弹起、亮度…）都会重建。
WindowSize windowSizeOf(BuildContext context) =>
    windowSizeForWidth(MediaQuery.sizeOf(context).width);

/// 纯函数版本，方便单测和 LayoutBuilder 里复用。
WindowSize windowSizeForWidth(double width) {
  if (width < Breakpoints.compact) return WindowSize.compact;
  if (width < Breakpoints.medium) return WindowSize.medium;
  if (width < Breakpoints.expanded) return WindowSize.expanded;
  if (width < Breakpoints.large) return WindowSize.large;
  return WindowSize.xlarge;
}

/// 自适应参数集合：按档位给出边距、列数、间距、字号缩放等。
///
/// 用法：
/// ```dart
/// final r = Responsive.of(context);
/// padding: EdgeInsets.symmetric(horizontal: r.pagePadding),
/// ```
class Responsive {
  const Responsive._({
    required this.size,
    required this.width,
    required this.height,
    required this.shortestSide,
    required this.isCompact,
    required this.isMedium,
    required this.isExpanded,
    required this.isLarge,
  });

  final WindowSize size;

  /// 逻辑宽度（dp）。
  final double width;

  /// 逻辑高度（dp）。竖屏/横屏判断和「一屏放几张卡」会用到。
  final double height;

  final bool isCompact;
  final bool isMedium;
  final bool isExpanded;
  final bool isLarge;

  factory Responsive.of(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    return Responsive.fromWidth(media.width, height: media.height);
  }

  factory Responsive.fromWidth(double width, {double height = 800}) {
    final size = windowSizeForWidth(width);
    return Responsive._(
      size: size,
      width: width,
      height: height,
      shortestSide: width < height ? width : height,
      isCompact: size == WindowSize.compact,
      isMedium: size == WindowSize.medium,
      isExpanded: size == WindowSize.expanded,
      isLarge: size == WindowSize.large || size == WindowSize.xlarge,
    );
  }

  /// 屏幕短边（dp）。
  ///
  /// 横屏下 `width` 会变成 800+，但**手机依然是手机**。
  /// 判断「设备是手机还是平板」必须看短边：
  ///   - 手机（竖屏 390 / 横屏宽 844）→ shortSide ≈ 390
  ///   * 平板（竖屏 834 / 横屏宽 1112）→ shortSide ≈ 834
  /// 这是 Android 官方推荐的设备分类口径（`smallestScreenWidthDp`）。
  final double shortestSide;

  /// 是否为手机（含横屏手机）。
  ///
  /// 阈值 600dp 是 Android 官方的「平板」分界线
  /// （`values-sw600dp` = 7 寸以上平板）。
  bool get isPhoneDevice => shortestSide < 600;

  /// 页面左右边距。
  ///
  /// 手机 16、平板 24、宽屏 32 —— 边距随屏幕变宽而增大，
  /// 但**不会无限增大**，否则宽屏上内容会被挤在中间一小条。
  double get pagePadding => switch (size) {
        WindowSize.compact => 16,
        WindowSize.medium => 20,
        WindowSize.expanded => 24,
        WindowSize.large => 32,
        WindowSize.xlarge => 40,
      };

  /// 卡片内部 padding。
  double get cardPadding => switch (size) {
        WindowSize.compact => 16,
        WindowSize.medium => 18,
        WindowSize.expanded => 20,
        WindowSize.large => 22,
        WindowSize.xlarge => 24,
      };

  /// 内容最大宽度。
  ///
  /// 宽屏上如果让正文铺满 1600dp，一行会有 100+ 字符，非常难读。
  /// 这里按「舒适阅读行长」封顶，超出的部分留白居中。
  double get contentMaxWidth => switch (size) {
        WindowSize.compact => double.infinity,
        WindowSize.medium => double.infinity,
        WindowSize.expanded => 900,
        WindowSize.large => 1200,
        WindowSize.xlarge => 1440,
      };

  /// 卡片网格的列数（内容卡片：视频/词卡/徽章这类）。
  int get gridColumns => switch (size) {
        WindowSize.compact => 2,
        WindowSize.medium => 3,
        WindowSize.expanded => 4,
        WindowSize.large => 5,
        WindowSize.xlarge => 6,
      };

  /// 列表/卡片之间的间距。
  double get gap => switch (size) {
        WindowSize.compact => 12,
        WindowSize.medium => 14,
        WindowSize.expanded => 16,
        WindowSize.large => 18,
        WindowSize.xlarge => 20,
      };

  /// 是否使用「侧边导航」而不是「底部导航」。
  ///
  /// 840dp 以上横向空间足够，侧栏比底栏更省纵向空间。
  bool get useSideNav => size.index >= WindowSize.expanded.index;

  /// 是否适合左右两栏布局（列表 | 详情）。
  bool get useTwoPane => size.index >= WindowSize.expanded.index;

  /// TV 安全边距（左右）。
  ///
  /// 电视存在「过扫描（overscan）」：不同品牌的面板会把画面外沿切掉一截，
  /// 比例从 0% 到 5% 不等。Android 官方建议按 1080p 留出 48dp / 27dp。
  ///
  /// `SafeArea` 只管系统栏（状态栏 / 导航栏），**管不了电视边缘** ——
  /// 这就是「手机上好好的，到电视上右上角按钮被切掉」的原因。
  /// 只有在 TV 形态下才额外加上这段边距。
  double tvSafeHorizontal(bool isTv) => isTv ? 48 : 0;

  /// TV 安全边距（上下）。
  double tvSafeVertical(bool isTv) => isTv ? 27 : 0;

  /// 是否显示装饰性的大插图（手机竖屏空间紧张时可以收起来）。
  bool get showHeroArt => !isCompact;

  /// 网格卡片宽高比。
  ///
  /// 列数越多，单卡越窄，需要稍微高一点才不会把标题压扁。
  double get gridCardAspect => switch (size) {
        WindowSize.compact => 0.78,
        WindowSize.medium => 0.82,
        WindowSize.expanded => 0.86,
        WindowSize.large => 0.88,
        WindowSize.xlarge => 0.9,
      };

  /// 替代散落的 `width >= N` 比较。
  bool atLeast(WindowSize other) => size.index >= other.index;
}

/// 向子树广播「当前是不是 TV 形态」。
///
/// 为什么不直接用 `AppScope.of(context).useTvLayout`：
/// `widgets.dart` 里的 `PageFrame` 需要它，但让 `widgets.dart` 反过来
/// 依赖 `app_scope.dart`（→ `app_state.dart`）会形成分层倒挂，
/// 也会让组件库无法在测试里单独使用。
///
/// 这里用一个最小的 `InheritedWidget` 把信息往下传，
/// 组件库只认这个，不关心 TV 标记是谁设的。
class TvFormFactor extends InheritedWidget {
  const TvFormFactor({super.key, required this.isTv, required super.child});

  /// 是否为 TV 形态（遥控器 + 远距离观看）。
  final bool isTv;

  /// 读当前形态。不在 [TvFormFactor] 子树里时返回 false（按手机/平板处理）。
  static bool isTvOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TvFormFactor>();
    return scope?.isTv ?? false;
  }

  @override
  bool updateShouldNotify(TvFormFactor oldWidget) => isTv != oldWidget.isTv;
}
