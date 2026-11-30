/// 主题 Token 原子层：**零 Flutter 依赖**。
///
/// 为什么单独一个文件：`doc/api/theme_architecture.md` 里的架构测试要求
/// 「Token 层不得使用 `AppColors.*` 字面语义名」。只有把这个文件收紧到
/// 纯 `Color(0x…)` 字面值，测试才能机械地验证这一点。
///
/// 依赖方向（单向，不可回环）：
///
/// ```
/// theme_tokens.dart   ← 纯字面值，无 import
///        ↑
/// theme.dart          ← AppColors / AppSpace / AppRadius（Primitive 层，保留兼容别名）
///        ↑
/// app_theme.dart      ← AppPalette / buildTheme（Semantic 层）
///        ↑
/// screens / widgets   ← 只读 context.palette.*
/// ```
///
/// [PrimitiveColors] 是 [AppColors] 的**真实定义处**，
/// `AppColors` 里每个常量都只是转发到这里，值完全一致，因此浅色主题零视觉差异。
library;

import 'dart:ui' show Color;

/// Primitive 层：原始色值，**不带用途**。
///
/// 组件不应该直接读它 —— 读 [AppPalette] 的语义字段（`context.palette.xxx`）。
/// 这一层唯一的合法读者是 `app_theme.dart` 里构建 [AppPalette] 的代码。
abstract final class PrimitiveColors {
  /* ---------------- 底色 / 表面 ---------------- */

  static const cream = Color(0xFFFAF6EB);
  static const paper = Color(0xFFFFFDF7);
  static const ink = Color(0xFF233D30);
  static const inkSoft = Color(0xFF5C6F63);
  static const line = Color(0xFFE7E0CF);

  /* ---------------- 品牌绿 ---------------- */

  static const moss = Color(0xFF3F8B60);
  static const forest = Color(0xFF245E44);
  static const lime = Color(0xFF93C47D);

  /* ---------------- 强调色 ---------------- */

  static const sun = Color(0xFFF7C357);
  static const coral = Color(0xFFEE896C);
  static const sky = Color(0xFFA8D6D6);
  static const lilac = Color(0xFF7870B0);
  static const peach = Color(0xFFF6D7B0);

  /// 选中态浅绿（chip 选中 / 导航选中 / 高亮底）：原先散落为 0xFFDDEBDD。
  static const selectedTint = Color(0xFFDDEBDD);

  /// 卡片渐变里的浅紫端（主题合集 / 课包封面）：原先散落为 0xFFEDE9FA。
  static const softLilac = Color(0xFFEDE9FA);

  /* ---------------- 图表 ---------------- */

  // Validated two-series chart palette (light surface #FFFDF7):
  // CVD ΔE 27.4, normal-vision ΔE 28.2, both ≥3:1 contrast.
  static const chartVideo = Color(0xFFB7791F);
  static const chartAudio = Color(0xFF6B4EAF);
  static const chartTrack = Color(0xFFEDE6D6);

  // Sequential heat ramp, validated on #FFFDF7: monotone L, visible steps,
  // light end 2.11:1. Empty days use chartTrack, not the first step.
  static const heatSteps = <Color>[
    heat1,
    heat2,
    heat3,
    heat4,
    heat5,
  ];

  static const heat1 = Color(0xFF93BC86);
  static const heat2 = Color(0xFF6CA46D);
  static const heat3 = Color(0xFF4E8F5D);
  static const heat4 = Color(0xFF34754B);
  static const heat5 = Color(0xFF245E44);

  /* ---------------- 补充 Token ---------------- */

  /// 深金色：用于「时长/硬币/奖励」类信息的正文。与 [chartVideo] 同值。
  static const dataGold = Color(0xFFB7791F);

  /// 金色文字（比 dataGold 深一档，保证小字号下的对比度）。
  static const inkGold = Color(0xFF9A6A12);

  /// 金色文字的更深一档（用于强调数字、徽章）。
  static const inkGoldDeep = Color(0xFF8A5410);

  /// 墨绿色文字（比 inkSoft 更绿，用于次级强调）。
  static const inkMoss = Color(0xFF4E7C6B);

  /// 薄荷浅底：信息卡的柔和绿底。
  static const mintSurface = Color(0xFFF2F7EA);

  /// 薄荷描边：与 [mintSurface] 配套。
  static const mintBorder = Color(0xFFCFE0C3);

  /// 庆祝动画的一次性金色（徽章、抽卡）。
  static const celebrateSoft = Color(0xFFFFE3A3);
  static const celebrateStrong = Color(0xFFFFC85C);

  /// 神话/稀有内容色（抽卡稀有度语义）。
  static const rarityGold = Color(0xFFFFB300);
  static const rarityPurple = Color(0xFF7C6BD6);

  /* ---------------- 内容语义色（阶段） ---------------- */

  /// 阶段色。内容语义，深浅主题共用（CVD 验证过的分类色）。
  static const stageColors = <Color>[
    Color(0xFFF4A261),
    Color(0xFF5C8D89),
    Color(0xFF7870B0),
    Color(0xFFD28F49),
  ];
}

/// 语义色板：只含 `Color` 字段，**不依赖 Flutter Material**。
///
/// 之所以和 `app_theme.dart` 里的 `AppPalette` 分开，是因为
/// `theme.dart` 需要在**不 import Material** 的前提下构造色板常量
/// （`theme.dart` 被测试直接 import，减一层依赖启动更快，
/// 也避免下面 `theme.dart → app_theme.dart → theme.dart` 的循环 import）。
///
/// `AppPalette` 会实现本类型，因此两者字段一一对应、可互相替换。
abstract interface class ThemePalette {
  Color get backgroundPrimary;
  Color get backgroundSecondary;
  Color get surfacePrimary;
  Color get surfaceSecondary;
  Color get surfaceRaised;
  Color get textPrimary;
  Color get textSecondary;
  Color get textDisabled;
  Color get borderDefault;
  Color get borderStrong;
  Color get brandPrimary;
  Color get onBrandPrimary;
  Color get brandSubtle;
  Color get accent;
  Color get onAccent;
  Color get success;
  Color get warning;
  Color get error;
  Color get onError;
  Color get focusRing;
  Color get scrim;

  /// 分类紫：内容分类（词卡类别、合集、课包…）的识别色。
  ///
  /// 不属于状态色也不属于品牌色 —— 它只用来区分「这是哪一类」，
  /// 所以必须有独立语义槽。深色下需提亮一档，否则在深底上发闷。
  Color get categoryPurple;

  /// 金数据色：「时长 / 硬币 / 奖励 / 提醒」这类信息性金色的正文色。
  ///
  /// 与 [_warning] 的区别：warning 表示「需要注意」，dataGold 只是视觉强调，
  /// 不带告警语义。两者在浅色下恰好同值，但语义不同，不能合并。
  Color get dataGold;

  /// 金数据色的**强调档**：用于需要比 [dataGold] 更跳一档的数字/强调文字。
  ///
  /// 浅色下比 dataGold 深一档（保证小字号下的对比度），
  /// 深色下反而要**更亮**才能从深底上跳出来。
  Color get dataGoldStrong;

  /// 提醒卡底色（浅黄）。
  ///
  /// 很多提醒类信息卡用「浅黄底 + 黄边框」表达。这个底色**必须**进色板：
  /// 若在页面里写死浅黄，深色主题下会出现一张刺眼的白卡。
  Color get warningSurface;

  /// 提醒卡描边。
  Color get warningBorder;

  bool get isDark;
}

/// 浅色板。值与既有 Primitive 一一对应，**浅色主题视觉零差异**。
const ThemePalette lightPalette = _LightPalette();

/// 深色板。
///
/// 取值原则（design.md §3.1「不使用纯黑」）：
/// - 背景用**带绿调的深墨**而不是 #000，儿童向界面用纯黑会显得压抑
/// - 层级靠「越靠前越亮」而不是加阴影（深色下阴影几乎不可见）
/// - 品牌绿的亮度必须提上来，否则森林绿在深底上对比度不足
/// - 焦点环改用更亮的阳光黄，保证深底上的 3:1
const ThemePalette darkPalette = _DarkPalette();

class _LightPalette implements ThemePalette {
  const _LightPalette();

  @override
  Color get backgroundPrimary => PrimitiveColors.cream;
  @override
  Color get backgroundSecondary => const Color(0xFFF7F1E3);
  @override
  Color get surfacePrimary => PrimitiveColors.paper;
  @override
  Color get surfaceSecondary => const Color(0xFFF1ECDF);
  @override
  Color get surfaceRaised => PrimitiveColors.paper;
  @override
  Color get textPrimary => PrimitiveColors.ink;
  @override
  Color get textSecondary => PrimitiveColors.inkSoft;
  @override
  Color get textDisabled => const Color(0xFF9AA79E);
  @override
  Color get borderDefault => PrimitiveColors.line;
  @override
  Color get borderStrong => const Color(0xFFCDC4AC);
  @override
  Color get brandPrimary => PrimitiveColors.forest;
  @override
  Color get onBrandPrimary => const Color(0xFFFFFFFF);
  @override
  Color get brandSubtle => PrimitiveColors.selectedTint;
  @override
  Color get accent => PrimitiveColors.sun;
  @override
  Color get onAccent => PrimitiveColors.ink;
  @override
  Color get success => PrimitiveColors.moss;
  @override
  Color get warning => PrimitiveColors.inkGold;
  @override
  Color get error => const Color(0xFFB4533F);
  @override
  Color get onError => const Color(0xFFFFFFFF);
  @override
  Color get focusRing => PrimitiveColors.sun;
  @override
  Color get scrim => const Color(0x66233D30);
  @override
  Color get categoryPurple => PrimitiveColors.lilac;

  @override
  Color get dataGold => PrimitiveColors.inkGold;

  @override
  Color get dataGoldStrong => PrimitiveColors.inkGoldDeep;

  @override
  Color get warningSurface => const Color(0xFFFFF5DA);

  @override
  Color get warningBorder => const Color(0xFFE9CE8D);

  @override
  bool get isDark => false;
}

class _DarkPalette implements ThemePalette {
  const _DarkPalette();

  @override
  Color get backgroundPrimary => const Color(0xFF16201B);
  @override
  Color get backgroundSecondary => const Color(0xFF1B2621);
  @override
  Color get surfacePrimary => const Color(0xFF1F2C26);
  @override
  Color get surfaceSecondary => const Color(0xFF25332C);
  @override
  Color get surfaceRaised => const Color(0xFF2B3A32);
  @override
  Color get textPrimary => const Color(0xFFF2F0E6);
  @override
  Color get textSecondary => const Color(0xFFA8B6AD);
  @override
  Color get textDisabled => const Color(0xFF6B7871);
  @override
  Color get borderDefault => const Color(0xFF33443B);
  @override
  Color get borderStrong => const Color(0xFF44584D);
  @override
  Color get brandPrimary => const Color(0xFF6FBF8E);
  @override
  Color get onBrandPrimary => const Color(0xFF10241A);
  @override
  Color get brandSubtle => const Color(0xFF24382E);
  @override
  Color get accent => const Color(0xFFF7C357);
  @override
  Color get onAccent => const Color(0xFF2A1F06);
  @override
  Color get success => const Color(0xFF6FBF8E);
  @override
  Color get warning => const Color(0xFFE3B44A);
  @override
  Color get error => const Color(0xFFE4836C);
  @override
  Color get onError => const Color(0xFF2A120D);
  @override
  Color get focusRing => const Color(0xFFF7C357);
  @override
  Color get scrim => const Color(0xCC0C1410);
  // 深色下紫必须提亮：lilac #7870B0 在 #1F2C26 上对比度仅 2.6:1。
  @override
  Color get categoryPurple => const Color(0xFFB4ADE6);

  // 深色下的金用 warning 色（已验证亮底上够亮），避免另写一个值。
  @override
  Color get dataGold => const Color(0xFFE3B44A);

  // 深色下「强调金」要更亮，而不是更深——深底上再加深就看不清了。
  @override
  Color get dataGoldStrong => const Color(0xFFF2CB72);

  // 深色下用暗金底而不是浅黄：浅黄会在深界面上刺眼，
  // 而且会让卡片看起来「不属于这个主题」。
  @override
  Color get warningSurface => const Color(0xFF332B14);

  @override
  Color get warningBorder => const Color(0xFF5A4820);

  @override
  bool get isDark => true;
}
