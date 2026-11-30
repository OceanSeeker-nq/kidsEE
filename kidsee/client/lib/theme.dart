import 'package:flutter/material.dart';

import 'responsive.dart';

class AppColors {
  static const cream = Color(0xFFFAF6EB);
  static const paper = Color(0xFFFFFDF7);
  static const ink = Color(0xFF233D30);
  static const inkSoft = Color(0xFF5C6F63);
  static const moss = Color(0xFF3F8B60);
  static const forest = Color(0xFF245E44);
  static const lime = Color(0xFF93C47D);
  static const sun = Color(0xFFF7C357);
  static const coral = Color(0xFFEE896C);
  static const sky = Color(0xFFA8D6D6);
  static const lilac = Color(0xFF7870B0);
  static const peach = Color(0xFFF6D7B0);
  static const line = Color(0xFFE7E0CF);
  // 选中态浅绿（chip 选中 / 导航选中 / 高亮底）：原先散落为 0xFFDDEBDD，统一到此。
  static const selectedTint = Color(0xFFDDEBDD);
  // 卡片渐变里的浅紫端（主题合集 / 课包封面）：原先散落为 0xFFEDE9FA。
  static const softLilac = Color(0xFFEDE9FA);
  // Validated two-series chart palette (light surface #FFFDF7):
  // CVD ΔE 27.4, normal-vision ΔE 28.2, both ≥3:1 contrast.
  static const chartVideo = Color(0xFFB7791F);
  static const chartAudio = Color(0xFF6B4EAF);
  static const chartTrack = Color(0xFFEDE6D6);
  // Sequential heat ramp, validated on #FFFDF7: monotone L, visible steps,
  // light end 2.11:1. Empty days use chartTrack, not the first step.
  static const heatSteps = [Color(0xFF93BC86), Color(0xFF6CA46D), Color(0xFF4E8F5D), Color(0xFF34754B), Color(0xFF245E44)];

  /* ------------------------------------------------------------------ */
  /* 补充 Token（design.md §12.2.1 A 类收回）                              */
  /* ------------------------------------------------------------------ */
  //
  // 下面这组原先散落在各页面里，同为金/绿色系却各写各的值，
  // 导致「同一个金色深浅不一」的观感问题。按 design.md 的要求收回 Token。

  /// 深金色：用于「时长/硬币/奖励」类信息的正文。
  /// 与 [chartVideo] 同值，图表里直接用 chartVideo 即可。
  static const dataGold = Color(0xFFB7791F);

  /// 金色文字（比 dataGold 深一档，保证在小字号下的对比度）。
  static const inkGold = Color(0xFF9A6A12);

  /// 金色文字的更深一档（用于强调数字、徽章）。
  /// 原散落值 #8A5410 / #6B4710 / #7A4A0E 亮度差异极小，统一到此。
  static const inkGoldDeep = Color(0xFF8A5410);

  /// 墨绿色文字（比 inkSoft 更绿，用于次级强调）。
  static const inkMoss = Color(0xFF4E7C6B);

  /// 薄荷浅底：信息卡的柔和绿底。
  static const mintSurface = Color(0xFFF2F7EA);

  /// 薄荷描边：与 [mintSurface] 配套。
  static const mintBorder = Color(0xFFCFE0C3);

  /// 庆祝动画的一次性金色（徽章、抽卡）。
  /// 属于「内容语义色」例外，不计入常规 UI 色，但为避免重复仍收在此处。
  static const celebrateSoft = Color(0xFFFFE3A3);
  static const celebrateStrong = Color(0xFFFFC85C);

  /// 神话/稀有内容色（抽卡稀有度语义）。
  static const rarityGold = Color(0xFFFFB300);
  static const rarityPurple = Color(0xFF7C6BD6);
}

/// 统一的间距刻度（4 的倍数）。页面/卡片里一律用这些，别再随手写 18/22/26。
class AppSpace {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 40;
}

/// 统一圆角刻度。
class AppRadius {
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 22;
  static const double xl = 28;
  static const double pill = 999;
}

/// 页面水平边距。
///
/// 已接入统一的 [Responsive] 档位（16/20/24/32/40），
/// 不再用 `width >= 900 ? 32 : 16` 这种孤立阈值。
/// 新代码优先用 `Responsive.of(context).pagePadding`，
/// 这个函数保留是为了兼容既有调用点。
double pagePad(BuildContext context) => Responsive.of(context).pagePadding;

const List<Color> kStageColors = [
  Color(0xFFF4A261),
  Color(0xFF5C8D89),
  Color(0xFF7870B0),
  Color(0xFFD28F49),
];

const List<String> kStageNames = ['入门', '提高', '进阶', '熟练'];

int stageIndexFor(String? stage) {
  final i = kStageNames.indexOf(stage ?? '');
  return i < 0 ? 0 : i;
}

Color stageColor(String? stage) => kStageColors[stageIndexFor(stage)];

String stageAsset(String? stage) {
  switch (stageIndexFor(stage)) {
    case 1:
      return 'assets/branding/stage-grow.png';
    case 2:
      return 'assets/branding/stage-advance.png';
    case 3:
      return 'assets/branding/stage-master.png';
    default:
      return 'assets/branding/stage-start.png';
  }
}

ThemeData buildAppTheme({bool tv = false}) {
  final scheme = const ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.forest,
    onPrimary: Colors.white,
    primaryContainer: Color(0xFFDDEBDD),
    onPrimaryContainer: AppColors.forest,
    secondary: AppColors.sun,
    onSecondary: AppColors.ink,
    secondaryContainer: Color(0xFFF9E7BB),
    onSecondaryContainer: Color(0xFF6A4B13),
    tertiary: AppColors.coral,
    onTertiary: Colors.white,
    tertiaryContainer: Color(0xFFF9DED4),
    onTertiaryContainer: Color(0xFF7E3E2E),
    error: Color(0xFFB4533F),
    onError: Colors.white,
    surface: AppColors.paper,
    onSurface: AppColors.ink,
    surfaceContainerHighest: Color(0xFFF1ECDF),
    onSurfaceVariant: AppColors.inkSoft,
    outline: AppColors.line,
    outlineVariant: Color(0xFFEFE9DB),
    shadow: Color(0x1A233D30),
    scrim: Color(0x66233D30),
    inverseSurface: AppColors.ink,
    onInverseSurface: AppColors.cream,
    inversePrimary: AppColors.lime,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.cream,
    fontFamilyFallback: const [
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Sans SC',
      'Source Han Sans SC',
      'sans-serif',
    ],
    visualDensity: tv ? VisualDensity.comfortable : VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
  );

  final text = base.textTheme.copyWith(
    displayLarge: const TextStyle(fontSize: 54, height: 1.06, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: -1.2),
    displayMedium: const TextStyle(fontSize: 42, height: 1.08, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: -0.8),
    displaySmall: const TextStyle(fontSize: 34, height: 1.1, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: -0.4),
    headlineLarge: const TextStyle(fontSize: 26, height: 1.16, fontWeight: FontWeight.w800, color: AppColors.ink),
    headlineMedium: const TextStyle(fontSize: 22, height: 1.18, fontWeight: FontWeight.w800, color: AppColors.ink),
    headlineSmall: const TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.ink),
    titleLarge: const TextStyle(fontSize: 17.5, height: 1.26, fontWeight: FontWeight.w800, color: AppColors.ink),
    titleMedium: const TextStyle(fontSize: 15, height: 1.28, fontWeight: FontWeight.w700, color: AppColors.ink),
    titleSmall: const TextStyle(fontSize: 13.5, height: 1.28, fontWeight: FontWeight.w700, color: AppColors.ink),
    bodyLarge: const TextStyle(fontSize: 15, height: 1.5, color: AppColors.ink),
    bodyMedium: const TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.ink),
    bodySmall: const TextStyle(fontSize: 12, height: 1.4, color: AppColors.inkSoft),
    labelLarge: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink),
    labelMedium: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft),
    labelSmall: const TextStyle(fontSize: 11, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.inkSoft),
  );

  return base.copyWith(
    textTheme: text,
    dividerColor: AppColors.line,
    cardTheme: CardThemeData(
      elevation: 0,
      color: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.cream,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
      iconTheme: const IconThemeData(color: AppColors.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.forest,
        foregroundColor: Colors.white,
        minimumSize: Size(tv ? 64 : 52, tv ? 58 : 52),
        padding: EdgeInsets.symmetric(horizontal: tv ? 30 : 22, vertical: tv ? 17 : 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: TextStyle(fontSize: tv ? 17 : 15, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.forest,
        minimumSize: Size(tv ? 64 : 48, tv ? 56 : 48),
        padding: EdgeInsets.symmetric(horizontal: tv ? 26 : 18, vertical: tv ? 15 : 12),
        side: const BorderSide(color: AppColors.line, width: 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: TextStyle(fontSize: tv ? 16 : 14, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.forest,
        padding: EdgeInsets.symmetric(horizontal: tv ? 20 : 12, vertical: 10),
        textStyle: TextStyle(fontSize: tv ? 16 : 14, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: tv ? 20 : 16),
      hintStyle: text.bodyMedium?.copyWith(color: AppColors.inkSoft.withValues(alpha: 0.65)),
      labelStyle: text.bodyMedium?.copyWith(color: AppColors.inkSoft),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.moss, width: 1.8)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.coral)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: AppColors.coral, width: 1.8)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.white,
      selectedColor: const Color(0xFFDDEBDD),
      side: const BorderSide(color: AppColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
      labelStyle: text.labelMedium?.copyWith(color: AppColors.inkSoft),
      secondaryLabelStyle: text.labelMedium?.copyWith(color: AppColors.forest),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: tv ? 86 : 72,
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      indicatorColor: const Color(0xFFDDEBDD),
      labelTextStyle: WidgetStatePropertyAll(text.labelMedium?.copyWith(fontSize: tv ? 14 : 12.5)),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(size: tv ? 30 : 25, color: selected ? AppColors.forest : AppColors.inkSoft);
      }),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: text.headlineSmall,
      contentTextStyle: text.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: AppColors.cream),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: AppColors.moss,
      inactiveTrackColor: AppColors.line,
      thumbColor: AppColors.forest,
      overlayColor: AppColors.moss.withValues(alpha: 0.12),
      trackHeight: 5,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.moss, linearTrackColor: AppColors.line),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(8)),
      textStyle: text.bodySmall?.copyWith(color: AppColors.cream),
    ),
  );
}

/* -------------------------------------------------------------------------- */
/* Date & display helpers                                                     */
/* -------------------------------------------------------------------------- */

const List<String> _weekdayCn = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

String pad2(int n) => n.toString().padLeft(2, '0');

String todayIso() {
  final now = DateTime.now();
  if (now.hour < 4) {
    final yesterday = now.subtract(const Duration(days: 1));
    return '${yesterday.year}-${pad2(yesterday.month)}-${pad2(yesterday.day)}';
  }
  return '${now.year}-${pad2(now.month)}-${pad2(now.day)}';
}

DateTime? parseIsoDate(String value) {
  final parts = value.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

String dateLabel(String? iso, {bool weekday = true, bool todayWord = true}) {
  if (iso == null || iso.isEmpty) return '';
  final date = parseIsoDate(iso);
  if (date == null) return iso;
  final nowIso = todayIso();
  final now = parseIsoDate(nowIso);
  var prefix = '${date.month}月${date.day}日';
  if (todayWord && now != null) {
    final diff = date.difference(now).inDays;
    if (diff == 0) prefix = '今天';
    if (diff == -1) prefix = '昨天';
  }
  if (!weekday) return prefix;
  return '$prefix · ${_weekdayCn[date.weekday - 1]}';
}

String weekdayLabel(String? iso) {
  final date = parseIsoDate(iso ?? '');
  if (date == null) return '';
  return _weekdayCn[date.weekday - 1];
}

String shortDate(String? iso) {
  final date = parseIsoDate(iso ?? '');
  if (date == null) return iso ?? '';
  return '${date.month}/${date.day}';
}

String greeting() {
  final hour = DateTime.now().hour;
  if (hour < 6) return '晚安';
  if (hour < 11) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
}

String durationLabel(int seconds) {
  if (seconds <= 0) return '0 秒';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  if (minutes == 0) return '$rest 秒';
  if (rest == 0) return '$minutes 分钟';
  return '$minutes 分 $rest 秒';
}

String quotaRemainingLabel(int seconds) {
  if (seconds < 0) return '不限时';
  if (seconds < 60) return '$seconds 秒';
  return '${seconds ~/ 60} 分钟';
}

String mediaLabel(String type, {bool verb = false}) {
  if (type == 'audio') return verb ? '听' : '音频';
  return verb ? '看' : '动画';
}

Color mediaColor(String type) => type == 'audio' ? AppColors.lilac : AppColors.sun;

IconData mediaIcon(String type) => type == 'audio' ? Icons.headphones_rounded : Icons.play_circle_fill_rounded;

String roleLabel(String role) => role == 'core' ? '核心' : '拓展';

String statusLabel(String status) {
  switch (status) {
    case 'completed':
      return '已完成';
    case 'in_progress':
      return '进行中';
    case 'locked':
      return '已锁定';
    case 'ended':
      return '已结束';
    case 'archived':
      return '已下架';
    case 'active':
      return '已上架';
    case 'draft':
      return '草稿';
    case 'pending':
      return '待开始';
    case 'expired':
      return '已过期';
    case 'skipped':
      return '已跳过';
    default:
      return '待开始';
  }
}
