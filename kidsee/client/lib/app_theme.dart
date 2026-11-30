/// 主题体系：**三形态 × 明暗双主题**。
///
/// ## 为什么单独一个文件
///
/// 原来的 `buildAppTheme({bool tv = false})` 有两个结构性问题（design.md §12.2 缺口 #1 / #2）：
///
/// 1. **只有二值维度**：`tv` 为真/假，平板拿到的字号、密度、触控尺寸
///    与手机**完全一致**。「平板只是一台大号手机」，横向空间没用起来。
/// 2. **只有浅色**：全项目零 `darkTheme`，夜间使用刺眼。
///
/// 这里把主题拆成正交的两个维度：
///
/// ```
/// FormFactor { mobile, tablet, tv }   ← 形态：决定尺寸/密度/字号
/// Brightness { light, dark }          ← 明暗：决定色值映射
/// ```
///
/// 二者相乘得到 6 套主题，全部由同一份 [AppPalette] 派生，不再分散硬编码。
///
/// ## Token 两层结构（design.md §3.2.1）
///
/// ```
/// Primitive（原始色值，不带用途）      Semantic（用途映射，组件只用这层）
///   AppColors.forest   ──────────►    palette.primary
///   AppColors.ink      ──────────►    palette.textPrimary
///   …                                  …
/// ```
///
/// 组件**只允许**读 Semantic 层。换肤/深色/多品牌时只改映射，组件代码零改动。
library;

import 'package:flutter/material.dart';

import 'responsive.dart';
import 'theme.dart';
import 'theme_tokens.dart';

/// 形态维度。
///
/// 这是**设备形态**，不是窗口宽度 —— 宽度由 [WindowSize] 单独描述。
/// 一台接鼠标的大屏平板是 [tablet] 不是 [tv]；
/// 一台逻辑宽 960dp 的电视是 [tv] 不是 [tablet]。
///
/// 判定依据是「观看距离 + 主输入设备」，由产品显式声明（design.md §2.1），
/// 不能只靠宽度推断。
enum FormFactor {
  /// 手机：触摸、近距离、单手握持。
  mobile,

  /// 平板 / 折叠屏展开 / 桌面窗口：触摸或鼠标，中近距离，横向空间充裕。
  tablet,

  /// 电视 / 机顶盒：遥控器、远距离（约 3 米）、强制横屏。
  tv;

  bool get isTv => this == FormFactor.tv;

  /// 尺寸放大系数：TV 远距离观看需要整体放大。
  ///
  /// 平板不放大 —— 平板的观看距离与手机接近，
  /// 盲目放大只会让内容变少。
  double get scale => switch (this) {
        FormFactor.mobile => 1,
        FormFactor.tablet => 1,
        FormFactor.tv => 1.08,
      };
}

/// 语义色板。**组件只能用这一层**，不要直接摸 [AppColors]。
///
/// 每个字段都是「用途」而不是「颜色名」，这样深色主题才能正确映射。
@immutable
class AppPalette extends ThemeExtension<AppPalette> implements ThemePalette {
  const AppPalette({
    required this.backgroundPrimary,
    required this.backgroundSecondary,
    required this.surfacePrimary,
    required this.surfaceSecondary,
    required this.surfaceRaised,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDisabled,
    required this.borderDefault,
    required this.borderStrong,
    required this.brandPrimary,
    required this.onBrandPrimary,
    required this.brandSubtle,
    required this.accent,
    required this.onAccent,
    required this.success,
    required this.warning,
    required this.error,
    required this.onError,
    required this.focusRing,
    required this.scrim,
    required this.categoryPurple,
    required this.dataGold,
    required this.dataGoldStrong,
    required this.warningSurface,
    required this.warningBorder,
    required this.isDark,
  });

  /* ---------------- 背景 / 表面 ---------------- */

  /// 页面底色。
  @override
  final Color backgroundPrimary;

  /// 次级底色（区块分隔、条纹）。
  @override
  final Color backgroundSecondary;

  /// 卡片 / 表面。
  @override
  final Color surfacePrimary;

  /// 次级表面（内嵌区块、输入框）。
  @override
  final Color surfaceSecondary;

  /// 浮起表面（弹窗、浮层、菜单）。
  @override
  final Color surfaceRaised;

  /* ---------------- 文字 ---------------- */

  @override
  final Color textPrimary;

  @override
  final Color textSecondary;

  @override
  final Color textDisabled;

  /* ---------------- 边框 ---------------- */

  @override
  final Color borderDefault;

  @override
  final Color borderStrong;

  /* ---------------- 品牌 / 强调 ---------------- */

  @override
  final Color brandPrimary;

  @override
  final Color onBrandPrimary;

  /// 品牌色的浅底（选中态背景、chip 选中）。
  @override
  final Color brandSubtle;

  @override
  final Color accent;

  @override
  final Color onAccent;

  /* ---------------- 状态 ---------------- */

  @override
  final Color success;

  @override
  final Color warning;

  @override
  final Color error;

  @override
  final Color onError;

  /* ---------------- 其他 ---------------- */

  /// TV / 键盘焦点环。
  @override
  final Color focusRing;

  /// 弹窗背后的遮罩。
  @override
  final Color scrim;

  /// 分类紫：内容分类（词卡类别、合集、课包…）的识别色。
  @override
  final Color categoryPurple;

  /// 金数据色：「时长 / 硬币 / 奖励 / 提醒」这类信息性金色的正文色。
  @override
  final Color dataGold;

  /// 金数据色的强调档。
  @override
  final Color dataGoldStrong;

  /// 提醒卡底色。
  @override
  final Color warningSurface;

  /// 提醒卡描边。
  @override
  final Color warningBorder;

  @override
  final bool isDark;

  /// 浅色板：沿用既有奶油底 + 森林绿（design.md §3.1）。
  ///
  /// 值来自 [PrimitiveColors]，与迁移前的 `AppColors.*` 逐一对应，
  /// 所以把组件从 `AppColors.paper` 改成 `context.palette.surfacePrimary`
  /// 在浅色主题下 **零视觉差异**。
  static const AppPalette light = AppPalette(
    backgroundPrimary: PrimitiveColors.cream,
    backgroundSecondary: Color(0xFFF7F1E3),
    surfacePrimary: PrimitiveColors.paper,
    surfaceSecondary: Color(0xFFF1ECDF),
    surfaceRaised: PrimitiveColors.paper,
    textPrimary: PrimitiveColors.ink,
    textSecondary: PrimitiveColors.inkSoft,
    textDisabled: Color(0xFF9AA79E),
    borderDefault: PrimitiveColors.line,
    borderStrong: Color(0xFFCDC4AC),
    brandPrimary: PrimitiveColors.forest,
    onBrandPrimary: Color(0xFFFFFFFF),
    brandSubtle: PrimitiveColors.selectedTint,
    accent: PrimitiveColors.sun,
    onAccent: PrimitiveColors.ink,
    success: PrimitiveColors.moss,
    warning: PrimitiveColors.inkGold,
    error: Color(0xFFB4533F),
    onError: Color(0xFFFFFFFF),
    focusRing: PrimitiveColors.sun,
    scrim: Color(0x66233D30),
    categoryPurple: PrimitiveColors.lilac,
    dataGold: PrimitiveColors.inkGold,
    dataGoldStrong: PrimitiveColors.inkGoldDeep,
    warningSurface: Color(0xFFFFF5DA),
    warningBorder: Color(0xFFE9CE8D),
    isDark: false,
  );

  /// 深色板。
  ///
  /// 取值原则（design.md §3.1「不使用纯黑」）：
  /// - 背景用**带绿调的深墨**而不是 #000，儿童向界面用纯黑会显得压抑
  /// - 层级靠「越靠前越亮」而不是加阴影（深色下阴影几乎不可见）
  /// - 品牌绿的亮度必须提上来，否则森林绿在深底上对比度不足
  /// - 焦点环改用更亮的阳光黄，保证深底上的 3:1
  static const AppPalette dark = AppPalette(
    backgroundPrimary: Color(0xFF16201B),
    backgroundSecondary: Color(0xFF1B2621),
    surfacePrimary: Color(0xFF1F2C26),
    surfaceSecondary: Color(0xFF25332C),
    surfaceRaised: Color(0xFF2B3A32),
    textPrimary: Color(0xFFF2F0E6),
    textSecondary: Color(0xFFA8B6AD),
    textDisabled: Color(0xFF6B7871),
    borderDefault: Color(0xFF33443B),
    borderStrong: Color(0xFF44584D),
    brandPrimary: Color(0xFF6FBF8E),
    onBrandPrimary: Color(0xFF10241A),
    brandSubtle: Color(0xFF24382E),
    // 深色下的阳光黄要再亮一档：浅色的 #F7C357 在深底上
    // 亮度不够，“焦点环/强调字”会发灰。
    accent: Color(0xFFFFD47A),
    onAccent: Color(0xFF2A1F06),
    success: Color(0xFF6FBF8E),
    warning: Color(0xFFE3B44A),
    error: Color(0xFFE4836C),
    onError: Color(0xFF2A120D),
    // 深色下的焦点环要更亮：浅色的 #F7C357 在深底上只有 2.4:1，
    // 达不到焦点指示器要求的 3:1。
    focusRing: Color(0xFFFFD47A),
    scrim: Color(0xCC0C1410),
    // 深底上紫必须提亮：lilac #7870B0 在 #1F2C26 上对比度仅 2.6:1。
    categoryPurple: Color(0xFFB4ADE6),
    dataGold: Color(0xFFE3B44A),
    // 深色下「强调金」要更亮（深底上再加深就看不清了）。
    dataGoldStrong: Color(0xFFF2CB72),
    warningSurface: Color(0xFF332B14),
    warningBorder: Color(0xFF5A4820),
    isDark: true,
  );

  static AppPalette forBrightness(Brightness b) =>
      b == Brightness.dark ? dark : light;

  @override
  AppPalette copyWith({
    Color? backgroundPrimary,
    Color? backgroundSecondary,
    Color? surfacePrimary,
    Color? surfaceSecondary,
    Color? surfaceRaised,
    Color? textPrimary,
    Color? textSecondary,
    Color? textDisabled,
    Color? borderDefault,
    Color? borderStrong,
    Color? brandPrimary,
    Color? onBrandPrimary,
    Color? brandSubtle,
    Color? accent,
    Color? onAccent,
    Color? success,
    Color? warning,
    Color? error,
    Color? onError,
    Color? focusRing,
    Color? scrim,
    Color? categoryPurple,
    Color? dataGold,
    Color? dataGoldStrong,
    Color? warningSurface,
    Color? warningBorder,
    bool? isDark,
  }) {
    return AppPalette(
      backgroundPrimary: backgroundPrimary ?? this.backgroundPrimary,
      backgroundSecondary: backgroundSecondary ?? this.backgroundSecondary,
      surfacePrimary: surfacePrimary ?? this.surfacePrimary,
      surfaceSecondary: surfaceSecondary ?? this.surfaceSecondary,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textDisabled: textDisabled ?? this.textDisabled,
      borderDefault: borderDefault ?? this.borderDefault,
      borderStrong: borderStrong ?? this.borderStrong,
      brandPrimary: brandPrimary ?? this.brandPrimary,
      onBrandPrimary: onBrandPrimary ?? this.onBrandPrimary,
      brandSubtle: brandSubtle ?? this.brandSubtle,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      onError: onError ?? this.onError,
      focusRing: focusRing ?? this.focusRing,
      scrim: scrim ?? this.scrim,
      categoryPurple: categoryPurple ?? this.categoryPurple,
      dataGold: dataGold ?? this.dataGold,
      dataGoldStrong: dataGoldStrong ?? this.dataGoldStrong,
      warningSurface: warningSurface ?? this.warningSurface,
      warningBorder: warningBorder ?? this.warningBorder,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return AppPalette(
      backgroundPrimary: c(backgroundPrimary, other.backgroundPrimary),
      backgroundSecondary: c(backgroundSecondary, other.backgroundSecondary),
      surfacePrimary: c(surfacePrimary, other.surfacePrimary),
      surfaceSecondary: c(surfaceSecondary, other.surfaceSecondary),
      surfaceRaised: c(surfaceRaised, other.surfaceRaised),
      textPrimary: c(textPrimary, other.textPrimary),
      textSecondary: c(textSecondary, other.textSecondary),
      textDisabled: c(textDisabled, other.textDisabled),
      borderDefault: c(borderDefault, other.borderDefault),
      borderStrong: c(borderStrong, other.borderStrong),
      brandPrimary: c(brandPrimary, other.brandPrimary),
      onBrandPrimary: c(onBrandPrimary, other.onBrandPrimary),
      brandSubtle: c(brandSubtle, other.brandSubtle),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      success: c(success, other.success),
      warning: c(warning, other.warning),
      error: c(error, other.error),
      onError: c(onError, other.onError),
      focusRing: c(focusRing, other.focusRing),
      scrim: c(scrim, other.scrim),
      categoryPurple: c(categoryPurple, other.categoryPurple),
      dataGold: c(dataGold, other.dataGold),
      dataGoldStrong: c(dataGoldStrong, other.dataGoldStrong),
      warningSurface: c(warningSurface, other.warningSurface),
      warningBorder: c(warningBorder, other.warningBorder),
      // 过渡到一半往哪边算？按 t 取目标值即可。
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

/// 形态 × 明暗 → 完整主题。
///
/// 这是**唯一**的主题构建入口。老的 `buildAppTheme({bool tv})` 只是
/// 它的薄壳，保留是为了兼容既有调用点。
ThemeData buildTheme({
  FormFactor formFactor = FormFactor.mobile,
  Brightness brightness = Brightness.light,
}) {
  final palette = AppPalette.forBrightness(brightness);
  final isTv = formFactor.isTv;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: palette.brandPrimary,
    onPrimary: palette.onBrandPrimary,
    primaryContainer: palette.brandSubtle,
    onPrimaryContainer: palette.textPrimary,
    secondary: palette.accent,
    onSecondary: palette.onAccent,
    secondaryContainer: palette.isDark
        ? const Color(0xFF3A2F14)
        : const Color(0xFFF9E7BB),
    onSecondaryContainer: palette.isDark
        ? const Color(0xFFF0DCA8)
        : const Color(0xFF6A4B13),
    tertiary: AppColors.coral,
    onTertiary: Colors.white,
    tertiaryContainer: palette.isDark
        ? const Color(0xFF3A211A)
        : const Color(0xFFF9DED4),
    onTertiaryContainer: palette.isDark
        ? const Color(0xFFF2C7B8)
        : const Color(0xFF7E3E2E),
    error: palette.error,
    onError: palette.onError,
    surface: palette.surfacePrimary,
    onSurface: palette.textPrimary,
    surfaceContainerHighest: palette.surfaceSecondary,
    onSurfaceVariant: palette.textSecondary,
    outline: palette.borderDefault,
    outlineVariant: palette.borderStrong,
    shadow: palette.isDark ? const Color(0x66000000) : const Color(0x1A233D30),
    scrim: palette.scrim,
    inverseSurface: palette.textPrimary,
    onInverseSurface: palette.backgroundPrimary,
    inversePrimary: palette.isDark ? AppColors.forest : AppColors.lime,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    // 把色板挂进 ThemeData，让 `context.palette` 能直接取到
    // 当前主题的那一份（嵌套 Theme 也正确）。
    extensions: <ThemeExtension<dynamic>>[palette],
    scaffoldBackgroundColor: palette.backgroundPrimary,
    fontFamilyFallback: const [
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Sans SC',
      'Source Han Sans SC',
      'sans-serif',
    ],
    // 平板不再与手机同密度：平板用 comfortable 让触控更舒展，
    // 这正是 design.md §12.2 缺口 #2 说的「平板主题维度」。
    visualDensity: switch (formFactor) {
      FormFactor.mobile => VisualDensity.standard,
      FormFactor.tablet => VisualDensity.comfortable,
      FormFactor.tv => VisualDensity.comfortable,
    },
    splashFactory: InkSparkle.splashFactory,
  );

  final text = _buildTextTheme(palette, formFactor);

  return base.copyWith(
    textTheme: text,
    dividerColor: palette.borderDefault,
    cardTheme: CardThemeData(
      elevation: 0,
      color: palette.surfacePrimary,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.backgroundPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
      iconTheme: IconThemeData(color: palette.textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.brandPrimary,
        foregroundColor: palette.onBrandPrimary,
        minimumSize: Size(isTv ? 64 : 52, isTv ? 58 : 52),
        padding: EdgeInsets.symmetric(
          horizontal: isTv ? 30 : 22,
          vertical: isTv ? 17 : 14,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: TextStyle(fontSize: isTv ? 17 : 15, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.brandPrimary,
        minimumSize: Size(isTv ? 64 : 48, isTv ? 56 : 48),
        padding: EdgeInsets.symmetric(
          horizontal: isTv ? 26 : 18,
          vertical: isTv ? 15 : 12,
        ),
        side: BorderSide(color: palette.borderDefault, width: 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: TextStyle(fontSize: isTv ? 16 : 14, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: palette.brandPrimary,
        padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 12, vertical: 10),
        textStyle: TextStyle(fontSize: isTv ? 16 : 14, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.surfaceSecondary,
      contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: isTv ? 20 : 16),
      hintStyle: text.bodyMedium?.copyWith(
        color: palette.textSecondary.withValues(alpha: 0.65),
      ),
      labelStyle: text.bodyMedium?.copyWith(color: palette.textSecondary),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.borderDefault),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.borderDefault),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.brandPrimary, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.error, width: 1.8),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: palette.surfaceSecondary,
      selectedColor: palette.brandSubtle,
      side: BorderSide(color: palette.borderDefault),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
      labelStyle: text.labelMedium?.copyWith(color: palette.textSecondary),
      secondaryLabelStyle: text.labelMedium?.copyWith(color: palette.brandPrimary),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: isTv ? 86 : 72,
      backgroundColor: palette.surfacePrimary,
      surfaceTintColor: Colors.transparent,
      indicatorColor: palette.brandSubtle,
      labelTextStyle: WidgetStatePropertyAll(
        text.labelMedium?.copyWith(fontSize: isTv ? 14 : 12.5),
      ),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: isTv ? 30 : 25,
          color: selected ? palette.brandPrimary : palette.textSecondary,
        );
      }),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: text.headlineSmall,
      contentTextStyle: text.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.isDark ? palette.surfaceRaised : AppColors.ink,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: palette.isDark ? palette.textPrimary : AppColors.cream,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: palette.brandPrimary,
      inactiveTrackColor: palette.borderDefault,
      thumbColor: palette.brandPrimary,
      overlayColor: palette.brandPrimary.withValues(alpha: 0.12),
      trackHeight: 5,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.brandPrimary,
      linearTrackColor: palette.borderDefault,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: palette.isDark ? palette.surfaceRaised : AppColors.ink,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: text.bodySmall?.copyWith(
        color: palette.isDark ? palette.textPrimary : AppColors.cream,
      ),
    ),
  );
}

/// 一对主题（浅 + 深），直接投给 `MaterialApp(theme:, darkTheme:)`。
///
/// 为什么需要它：`MaterialApp` 是拿 **`ThemeData`** 而不是 `Brightness`
/// 决定用哪套主题的。如果只传 `theme:`，深色模式根本不会生效 ——
/// 光有 [AppPalette.dark] 没用，必须把两个 `ThemeData` 都交给框架。
@immutable
class ThemeSet {
  const ThemeSet({required this.light, required this.dark});

  /// 浅色主题（`MaterialApp.theme`）。
  final ThemeData light;

  /// 深色主题（`MaterialApp.darkTheme`）。
  final ThemeData dark;
}

/// 按形态一次性构建浅/深两套主题。
///
/// ```dart
/// final themes = buildThemeSet(FormFactor.mobile);
/// MaterialApp(
///   theme: themes.light,
///   darkTheme: themes.dark,
///   themeMode: ThemeMode.system,
/// );
/// ```
ThemeSet buildThemeSet(FormFactor formFactor) => ThemeSet(
      light: buildTheme(formFactor: formFactor),
      dark: buildTheme(formFactor: formFactor, brightness: Brightness.dark),
    );

/// 字阶。形态维度体现在**基础字号**上：
/// TV 整体放大，平板保持手机字号但行高稍放宽（横向空间大，不必挤）。
TextTheme _buildTextTheme(AppPalette p, FormFactor f) {
  final s = f.scale;
  final ink = p.textPrimary;
  final soft = p.textSecondary;
  // 平板：行高 +0.04，长行在宽屏上更好读。
  final lhBoost = f == FormFactor.tablet ? 0.04 : 0.0;

  double fs(double v) => v * s;

  return TextTheme(
    displayLarge: TextStyle(
        fontSize: fs(54), height: 1.06, fontWeight: FontWeight.w900, color: ink, letterSpacing: -1.2),
    displayMedium: TextStyle(
        fontSize: fs(42), height: 1.08, fontWeight: FontWeight.w900, color: ink, letterSpacing: -0.8),
    displaySmall: TextStyle(
        fontSize: fs(34), height: 1.1, fontWeight: FontWeight.w900, color: ink, letterSpacing: -0.4),
    headlineLarge: TextStyle(
        fontSize: fs(26), height: 1.16 + lhBoost, fontWeight: FontWeight.w800, color: ink),
    headlineMedium: TextStyle(
        fontSize: fs(22), height: 1.18 + lhBoost, fontWeight: FontWeight.w800, color: ink),
    headlineSmall: TextStyle(
        fontSize: fs(19), height: 1.2 + lhBoost, fontWeight: FontWeight.w800, color: ink),
    titleLarge: TextStyle(
        fontSize: fs(17.5), height: 1.26 + lhBoost, fontWeight: FontWeight.w800, color: ink),
    titleMedium: TextStyle(
        fontSize: fs(15), height: 1.28 + lhBoost, fontWeight: FontWeight.w700, color: ink),
    titleSmall: TextStyle(
        fontSize: fs(13.5), height: 1.28 + lhBoost, fontWeight: FontWeight.w700, color: ink),
    bodyLarge: TextStyle(fontSize: fs(15), height: 1.5 + lhBoost, color: ink),
    bodyMedium: TextStyle(fontSize: fs(13.5), height: 1.45 + lhBoost, color: ink),
    bodySmall: TextStyle(fontSize: fs(12), height: 1.4 + lhBoost, color: soft),
    labelLarge: TextStyle(fontSize: fs(14), fontWeight: FontWeight.w700, color: ink),
    labelMedium: TextStyle(fontSize: fs(12), fontWeight: FontWeight.w700, color: soft),
    labelSmall: TextStyle(
        fontSize: fs(11), height: 1.25, fontWeight: FontWeight.w700, color: soft),
  );
}

/// 便捷：从 [BuildContext] 读当前语义色板。
///
/// 组件里优先用它，而不是直接 `AppColors.xxx` ——
/// 否则深色主题下会拿到错误的色值。
extension AppPaletteContext on BuildContext {
  /// 当前主题的语义色板。
  ///
  /// 先从 `ThemeData.extensions` 拿 —— 这样嵌套 `Theme`（比如分享卡
  /// 强制浅色）拿到的就是**那个主题的**色板；拿不到时再按
  /// `Theme.of(context).brightness` 反查。
  AppPalette get palette {
    final theme = Theme.of(this);
    // 先读挂在本主题上的色板。
    final ext = theme.extension<AppPalette>();
    if (ext != null) return ext;
    // 兜底：这个 ThemeData 不是 buildTheme 造的（例如测试里手写的
    // ThemeData），按 brightness 反查一份。
    return AppPalette.forBrightness(theme.brightness);
  }
}
