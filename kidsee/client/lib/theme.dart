import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'responsive.dart';
import 'theme_tokens.dart';

export 'app_theme.dart'
    show FormFactor, AppPalette, buildTheme, AppPaletteContext, buildThemeSet, ThemeSet;
export 'theme_tokens.dart' show PrimitiveColors, ThemePalette, lightPalette, darkPalette;

/// **Primitive 层**：原始色值，不带用途。
///
/// ⚠️ 组件**不要直接读这里**。这些是「浅色主题专用值」，
/// 深色主题下会显示成浅底深字，完全错误。
///
/// 正确写法是读 Semantic 层：[AppPalette]（`context.palette.xxx`）。
///
/// | 这里的写法（❌ 组件里不要用） | 应该改成（✅） |
/// |---|---|
/// | `AppColors.cream` | `context.palette.backgroundPrimary` |
/// | `AppColors.paper` | `context.palette.surfacePrimary` |
/// | `AppColors.ink` | `context.palette.textPrimary` |
/// | `AppColors.inkSoft` | `context.palette.textSecondary` |
/// | `AppColors.line` | `context.palette.borderDefault` |
/// | `AppColors.forest` | `context.palette.brandPrimary` |
/// | `AppColors.selectedTint` | `context.palette.brandSubtle` |
/// | `AppColors.sun`（焦点环） | `context.palette.focusRing` |
///
/// 真实定义在 [PrimitiveColors]（`theme_tokens.dart`，零 Flutter 依赖）。
/// 这里全部是指向它的别名，值完全一致 —— 所以迁移到语义层时
/// **浅色主题零视觉差异**。
///
/// 合法的剩余用法只有四种：
/// 1. `app_theme.dart` 里构建 [AppPalette] 的映射表
/// 2. 图表色（[heatSteps] / [chartVideo] / [chartAudio] / [chartTrack]）
/// 3. 内容语义色（[kStageColors]、抽卡稀有度、庆祝动画）
/// 4. `static const` 里拿不到 `BuildContext` 的默认参数
class AppColors {
  static const cream = PrimitiveColors.cream;
  static const paper = PrimitiveColors.paper;
  static const ink = PrimitiveColors.ink;
  static const inkSoft = PrimitiveColors.inkSoft;
  static const moss = PrimitiveColors.moss;
  static const forest = PrimitiveColors.forest;
  static const lime = PrimitiveColors.lime;
  static const sun = PrimitiveColors.sun;
  static const coral = PrimitiveColors.coral;
  static const sky = PrimitiveColors.sky;
  static const lilac = PrimitiveColors.lilac;
  static const peach = PrimitiveColors.peach;
  static const line = PrimitiveColors.line;
  static const selectedTint = PrimitiveColors.selectedTint;
  static const softLilac = PrimitiveColors.softLilac;
  static const chartVideo = PrimitiveColors.chartVideo;
  static const chartAudio = PrimitiveColors.chartAudio;
  static const chartTrack = PrimitiveColors.chartTrack;
  static const heatSteps = PrimitiveColors.heatSteps;

  static const dataGold = PrimitiveColors.dataGold;
  static const inkGold = PrimitiveColors.inkGold;
  static const inkGoldDeep = PrimitiveColors.inkGoldDeep;
  static const inkMoss = PrimitiveColors.inkMoss;
  static const mintSurface = PrimitiveColors.mintSurface;
  static const mintBorder = PrimitiveColors.mintBorder;
  static const celebrateSoft = PrimitiveColors.celebrateSoft;
  static const celebrateStrong = PrimitiveColors.celebrateStrong;
  static const rarityGold = PrimitiveColors.rarityGold;
  static const rarityPurple = PrimitiveColors.rarityPurple;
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

/// 阶段色：**内容语义色**，深浅主题共用（CVD 验证过的分类色，不随明暗切换）。
const List<Color> kStageColors = PrimitiveColors.stageColors;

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

/// 兼容入口。
///
/// 实际实现已迁到 [app_theme.dart] 的 `buildTheme(formFactor:, brightness:)`，
/// 那里支持三形态 × 明暗双主题。这个函数只为既有调用点保留，
/// 新代码直接用 `buildTheme`。
ThemeData buildAppTheme({bool tv = false}) => buildTheme(
      formFactor: tv ? FormFactor.tv : FormFactor.mobile,
    );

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
