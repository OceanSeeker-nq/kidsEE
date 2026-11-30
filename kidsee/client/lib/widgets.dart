import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adaptive_overlays.dart';
import 'errors.dart';
import 'local/local_app.dart';
import 'media_url.dart';
import 'motion.dart';
import 'responsive.dart';
import 'theme.dart';

class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.child,
    this.padded = true,
    this.maxWidth,
  });

  final Widget child;
  final bool padded;

  /// 覆盖默认的内容最大宽度。
  ///
  /// 传 null 时走 [Responsive.contentMaxWidth]（手机不限、宽屏封顶）。
  /// 之前每个页面自己传 1440，导致手机/平板/桌面三档内容宽度不一致。
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      // 深色下不能沿用浅色渐变（会变成「浅底深字」）。
      // 深色用一套同色相的「深墨绿」渐变，只有 3~4 个亮度步进，
      // 保证和 palette.backgroundPrimary(#16201B) 属于同一个视觉家族。
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF141C18), Color(0xFF18211C), Color(0xFF161F1A)]
              : const [Color(0xFFFDF8EC), Color(0xFFF7F1E3), Color(0xFFF2F6E9)],
        ),
      ),
      child: Stack(
        children: [
          // 光斑在深色下：
          // 1) 最低一档只保留 alpha 0.12 —— 否则浅奶油色块贴在深底上会像脏点；
          // 2) 色相换成低饱和的墨绿/苔绿，而不是阳光黄/薄荷青。
          Positioned(
            top: -160,
            right: -100,
            child: _Blob(
              size: 420,
              color: dark ? const Color(0x334A6B57) : const Color(0x33F7C357),
            ),
          ),
          Positioned(
            bottom: -180,
            left: -130,
            child: _Blob(
              size: 460,
              color: dark ? const Color(0x2E3E5B49) : const Color(0x2E93C47D),
            ),
          ),
          Positioned(
            top: 220,
            left: -160,
            child: _Blob(
              size: 300,
              color: dark ? const Color(0x222F4A40) : const Color(0x22A8D6D6),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final r = Responsive.of(context);
                // TV 形态额外加安全边距：电视有过扫描（overscan），
                // 面板会把画面外沿切掉一截，SafeArea 管不了这个。
                // 官方建议 1080p 下留 48dp / 27dp。
                final isTv = TvFormFactor.isTvOf(context);
                final horizontal =
                    (padded ? r.pagePadding : 0.0) + r.tvSafeHorizontal(isTv);
                final vertical = r.tvSafeVertical(isTv);
                final content = ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: maxWidth ?? r.contentMaxWidth,
                  ),
                  child: child,
                );
                return Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontal,
                      vertical: vertical,
                    ),
                    child: content,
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

class _Blob extends StatelessWidget {
  const _Blob({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // 纯装饰光斑：读屏必须跳过，否则 TalkBack 会读到空节点。
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 44, this.showText = true, this.compact = false, this.light = false});

  final double size;
  final bool showText;
  final bool compact;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final textColor = light ? Colors.white : p.textPrimary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.28),
            // 深色下阴影不可见，改用 0 阴影（logo 本身自带底色）。
            boxShadow: [
              BoxShadow(
                color: p.isDark
                    ? Colors.black.withValues(alpha: 0.45)
                    : AppColors.ink.withValues(alpha: 0.10),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset('assets/branding/app-icon.png', fit: BoxFit.cover),
        ),
        if (showText) ...[
          SizedBox(width: compact ? 10 : 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '小芽成长',
                style: TextStyle(
                  fontSize: compact ? 17 : 21,
                  height: 1.1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: textColor,
                ),
              ),
              if (!compact)
                Text(
                  'SPROUT FAMILY',
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.2,
                    color: textColor.withValues(alpha: 0.52),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.color,
    this.border,
    this.radius = 24,
    this.onTap,
    this.shadow = true,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Border? border;
  final double radius;
  final VoidCallback? onTap;
  final bool shadow;

  /// 可点击卡片的读屏标签（说明**点了会去哪**，如「打开 小猪佩奇」）。
  ///
  /// 传 null 时由子节点自然撑起语义（例如卡内已有标题文字）。
  /// 只在 [onTap] 非空时生效。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    // 默认色必须在 build 里解析：`const` 默认参数拿不到 [BuildContext]，
    // 写死 `AppColors.paper` 会让深色主题下的卡片依旧是白底。
    final p = context.palette;
    final content = AnimatedContainer(
      // 卡片的底色/边框随主题切换。减少动效时零时长，直接换色（颜色仍可见）。
      duration: context.motion.short,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.surfacePrimary,
        borderRadius: BorderRadius.circular(radius),
        border: border ?? Border.all(color: p.borderDefault.withValues(alpha: p.isDark ? 1 : 0.8)),
        // 深色下阴影几乎不可见，改用一层极淡的黑色抬升，避免卡片陷入背景。
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: p.isDark
                      ? const Color(0x33000000)
                      : AppColors.ink.withValues(alpha: 0.045),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: child,
    );
    if (onTap == null) return content;
    return TvFocus(
      borderRadius: radius,
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: content,
    );
  }
}

/// Wraps a tappable surface with a visible keyboard/remote focus ring.
class TvFocus extends StatefulWidget {
  const TvFocus({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = 20,
    this.autofocus = false,
    this.focusColor,
    this.scale = 1.012,
    this.semanticLabel,
    this.semanticHint,
    this.semanticSelected,
    this.semanticValue,
    this.mergeSemantics = true,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// 长按（触摸端）或遥控长按。用于「长按删除」这类隐性操作。
  final VoidCallback? onLongPress;
  final double borderRadius;
  final bool autofocus;

  /// 焦点环颜色。
  ///
  /// 传 null（默认）时读 `context.palette.focusRing` —— 深色下会自动换成
  /// 更亮的阳光黄，保证深底上依然有 3:1 的可见度。
  final Color? focusColor;
  final double scale;

  /// 读屏标签。用于「只有图标、没有文字」的可点击元素，如底部导航图标。
  ///
  /// **不传**时（默认）保留子节点自身的语义（卡片内已有标题/副标题），
  /// 避免把信息量大的子节点压成一句空话。
  final String? semanticLabel;

  /// 操作提示，如「按下回车播放」「回车打开」。仅在按钮类元素上有意义。
  final String? semanticHint;

  /// 选中态（导航栏/侧边栏 tab）。null 表示该元素没有选中概念。
  final bool? semanticSelected;

  /// 附加数值（如进度的百分比）。
  final String? semanticValue;

  /// 是否把整棵子树合并为一个读屏焦点。
  ///
  /// true（默认）：卡片会读成「小猪佩奇 第 3 集 12 分钟」这样一句，
  /// 而不是拆成 4 个独立节点逐个朗读。
  final bool mergeSemantics;

  @override
  State<TvFocus> createState() => _TvFocusState();
}

class _TvFocusState extends State<TvFocus> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  void _handleTap() {
    // 触屏点击是高频「爽点」动作，统一给一次轻触感。
    HapticFeedback.selectionClick();
    widget.onTap?.call();
  }

  void _handleLongPress() {
    HapticFeedback.mediumImpact();
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final interactive = widget.onTap != null || widget.onLongPress != null;
    // 只在「可交互」或「显式给了 label/value」时注入语义，
    // 纯展示型 TvFocus 保持完全透明，不增加读屏噪音。
    final needsSemantics =
        interactive ||
        widget.semanticLabel != null ||
        widget.semanticValue != null ||
        widget.semanticSelected != null;
    final inner = _buildInteractive(context, radius, interactive);
    if (!needsSemantics) return inner;
    return Semantics(
      container: true,
      button: widget.onTap != null,
      enabled: interactive,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      value: widget.semanticValue,
      selected: widget.semanticSelected,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      // 合并子树，让「图标 + 标题 + 副标题」读成一句话；
      // 但 label 由调用方显式给出时，排除子节点避免重复朗读。
      excludeSemantics: widget.mergeSemantics && widget.semanticLabel != null,
      child: widget.mergeSemantics && widget.semanticLabel == null
          ? MergeSemantics(child: inner)
          : inner,
    );
  }

  Widget _buildInteractive(BuildContext context, BorderRadius radius, bool interactive) {
    final focusColor = widget.focusColor ?? context.palette.focusRing;
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      enabled: interactive,
      mouseCursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (intent) {
            HapticFeedback.selectionClick();
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: AnimatedScale(
        // 触屏按下时做一次轻微内缩，给出「按下去」的物理反馈；
        // 焦点态（遥控/键盘）沿用原放大，二者语义不同、互不冲突。
        //
        // 无障碍：这里**不用** motion.scale() 把缩放压成 1.0。
        // 焦点可见性优先级高于减少动效 —— WCAG 2.2 §2.4.7/§2.4.11 要求
        // 焦点指示器必须清晰可见，遥控器/键盘用户靠这个放大 + 焦点环
        // 判断「我现在在哪」。所以只缩短时长（120ms → micro，reduce 时 0ms），
        // 保留缩放幅度本身。
        scale: _focused ? widget.scale : (_pressed ? 0.97 : 1),
        duration: context.motion.micro,
        child: Material(
          type: MaterialType.transparency,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap == null ? null : _handleTap,
            onLongPress: widget.onLongPress == null ? null : _handleLongPress,
            onHighlightChanged: (value) {
              if (_pressed != value) setState(() => _pressed = value);
            },
            borderRadius: radius,
            splashColor: focusColor.withValues(alpha: 0.12),
            highlightColor: focusColor.withValues(alpha: 0.06),
            child: AnimatedContainer(
              // 焦点环的淡入。同样只缩短时长、不取消：焦点环必须在任何
              // 无障碍设置下都画出来（reduce 时 0ms 直接出现，反而更快被看到）。
              duration: context.motion.micro,
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: _focused ? focusColor : Colors.transparent,
                  width: _focused ? 3 : 3,
                ),
                boxShadow: _focused
                    ? [
                        BoxShadow(
                          color: focusColor.withValues(alpha: 0.45),
                          blurRadius: 22,
                          spreadRadius: 2,
                        ),
                      ]
                    : _hovered
                        ? [
                            BoxShadow(
                              color: context.palette.textPrimary
                                  .withValues(alpha: 0.10),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ]
                        : null,
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class NetworkCover extends StatelessWidget {
  const NetworkCover({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.radius = 20,
    this.fit = BoxFit.cover,
    this.icon,
    this.semanticLabel,
  });

  final String url;
  final double? width;
  final double? height;
  final double radius;
  final BoxFit fit;
  final IconData? icon;

  /// 图片的替代文本（alt）：用一句话描述这张图**表示什么内容**。
  ///
  /// 传 null 表示这张图纯装饰（已有相邻文字说清楚了），
  /// 整块会被排除出语义树，读屏不会读到「图片」。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final resolved = absoluteMediaUrl(url);
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: resolved.isEmpty
            ? _placeholder(context)
            : Image.network(
                resolved,
                fit: fit,
                width: width,
                height: height,
                filterQuality: FilterQuality.medium,
                errorBuilder: (context, error, stack) => _placeholder(context),
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      _placeholder(context),
                      Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            value: progress.expectedTotalBytes == null
                                ? null
                                : progress.cumulativeBytesLoaded / progress.expectedTotalBytes!,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
    final label = semanticLabel;
    if (label == null) {
      // 纯装饰图：不占读屏焦点。
      return ExcludeSemantics(child: image);
    }
    return Semantics(image: true, label: label, child: image);
  }

  Widget _placeholder(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      // 古铜 → 薄荷的浅色渐变在深色下太亮，换成一个由 surfaceSecondary
      // 过渡到 brandSubtle 的深色渐变，保持「占位图比卡片略暗」的层级。
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.isDark
              ? [p.surfaceSecondary, p.brandSubtle]
              : const [Color(0xFFE9DCC1), Color(0xFFCFE3CC)],
        ),
      ),
      child: Center(
        child: Icon(
          icon ?? Icons.image_rounded,
          color: p.isDark
              ? p.textSecondary.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.75),
          size: (width ?? height ?? 56) * 0.32,
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    this.icon,
    this.padding = EdgeInsets.zero,
  });

  final String title;
  final String? subtitle;
  final Widget? action;
  final IconData? icon;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: p.brandPrimary,
                borderRadius: BorderRadius.circular(11),
              ),
              // 深色下 brandPrimary 是浅绿，图标必须用 onBrandPrimary（深色）
              // 才看得见；浅色下 onBrandPrimary 是白色，但历史上这里用的是
              // 阳光黄，所以仍按 isDark 分流，保证浅色零视觉差异。
              child: Icon(
                icon,
                color: p.isDark ? p.onBrandPrimary : p.accent,
                size: 19,
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.headlineSmall),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    this.color,
    this.background,
    this.icon,
    this.compact = false,
    this.border,
    this.semanticLabel,
  });

  final String label;

  /// 文字色。传 null（默认）时读 `context.palette.brandPrimary`。
  final Color? color;
  final Color? background;
  final IconData? icon;
  final bool compact;
  final Border? border;

  /// 覆盖读屏文案。默认直接读 [label]，例如「已掌握」。
  ///
  /// 仅在标签本身脱离上下文会歧义时才需要传，
  /// 例如「L2」→「级别 2」。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    // 实现要点（踩过的坑）：
    //  Row(mainAxisSize.min) + Flexible 会让 Flexible 拿到 0 可用宽度，
    //  Flutter 会报 “overflowed by 99xxx pixels”。
    //  正确写法：Row 用 max（铺满给定宽度），外层用 IntrinsicWidth 包一层
    //  让 Pill 整体收缩到内容宽度，同时保留 ellipsis 能力。
    final resolved = color ?? context.palette.brandPrimary;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: compact ? 13 : 15, color: resolved),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              color: resolved,
              fontSize: compact ? 11 : 12.5,
              height: 1.25,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );

    return Container(
      constraints: BoxConstraints(maxWidth: compact ? 180 : 220),
      padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12, vertical: compact ? 4 : 6),
      decoration: BoxDecoration(
        color: background ?? resolved.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
        border: border,
      ),
      // 标签类：整体读成一句，不把图标和文字拆成两个焦点。
      child: Semantics(
        container: true,
        label: semanticLabel ?? label,
        excludeSemantics: true,
        child: content,
      ),
    );
  }
}

class AppProgressBar extends StatelessWidget {
  const AppProgressBar({
    super.key,
    required this.value,
    this.color,
    this.background,
    this.height = 8,
    this.radius = 99,
    this.semanticLabel,
  });

  final double value;

  /// 进度色。传 null（默认）时读 `context.palette.success`。
  final Color? color;

  /// 轨道色。传 null（默认）时读 `context.palette.borderDefault`。
  final Color? background;
  final double height;
  final double radius;

  /// 进度条名称，如「今日目标」「本集进度」。
  ///
  /// 传 null 时该进度条不进入语义树（已被周围的文字 / StatTile 表达过），
  /// 避免同一数值被重复朗读两遍。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fillColor = color ?? p.success;
    final trackColor = background ?? p.borderDefault;
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: trackColor),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [fillColor.withValues(alpha: 0.82), fillColor],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final label = semanticLabel;
    if (label == null) return ExcludeSemantics(child: bar);
    final percent = (value.clamp(0.0, 1.0) * 100).round();
    return Semantics(
      container: true,
      label: label,
      value: '$percent%',
      child: ExcludeSemantics(child: bar),
    );
  }
}

class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    required this.child,
    this.size = 96,
    this.stroke = 9,
    this.color,
    this.track,
    this.semanticLabel,
  });

  final double value;
  final Widget child;
  final double size;
  final double stroke;

  /// 进度色。传 null（默认）时读 `context.palette.success`。
  final Color? color;

  /// 环形轨道色。传 null（默认）时读 `context.palette.borderDefault`。
  final Color? track;

  /// 环形进度名称，如「本周完成度」。
  ///
  /// 传 null 时不注入额外语义（子节点自带的文案就是最好的描述）。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ring = SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              value: value.clamp(0.0, 1.0),
              strokeWidth: stroke,
              strokeCap: StrokeCap.round,
              backgroundColor: track ?? p.borderDefault,
              valueColor: AlwaysStoppedAnimation(color ?? p.success),
            ),
          ),
          child,
        ],
      ),
    );
    final label = semanticLabel;
    if (label == null) return ring;
    final percent = (value.clamp(0.0, 1.0) * 100).round();
    return Semantics(
      container: true,
      label: label,
      value: '$percent%',
      child: ring,
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.value,
    required this.label,
    this.icon,
    this.color,
    this.compact = false,
    this.semanticLabel,
  });

  final String value;
  final String label;
  final IconData? icon;

  /// 强调色。传 null（默认）时读 `context.palette.brandPrimary`。
  final Color? color;
  final bool compact;

  /// 自定义读屏顺序/句式。
  ///
  /// 默认把 value 和 label 合成为「{label} {value}」一句
  /// （如「今日视频 12 分钟」），而不是先读「12 分钟」再读「今日视频」。
  /// 需要特殊句式时（如「已连续学习 7 天」）才需要传入。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final resolved = color ?? context.palette.brandPrimary;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16, vertical: compact ? 10 : 14),
      decoration: BoxDecoration(
        color: resolved.withValues(alpha: 0.075),
        borderRadius: BorderRadius.circular(16),
      ),
      // 数字 + 标签合并为一个读屏焦点，孩子听到的是
      // 一句完整的话，而不是被拆成两个孤立节点。
      child: Semantics(
        container: true,
        label: semanticLabel ?? '$label $value',
        excludeSemantics: true,
        child: _buildRow(context, resolved),
      ),
    );
  }

  Widget _buildRow(BuildContext context, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: color, size: compact ? 18 : 22),
          SizedBox(width: compact ? 6 : 9),
        ],
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 16 : 20,
                  height: 1.1,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 等宽统计网格：把一组 [StatTile] 铺满整行、等宽对齐，避免裸 Wrap
/// 左对齐导致右侧留大片空白。列数随可用宽度自适应。
class StatGrid extends StatelessWidget {
  const StatGrid({
    super.key,
    required this.children,
    this.minTileWidth = 150,
    this.spacing = 10,
  });

  final List<Widget> children;

  /// 每块的最小宽度，据此算一行能放几个（越多越好，至少 1 个）。
  final double minTileWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        // 根据实际可用宽度决定列数。
        var columns = ((maxWidth + spacing) / (minTileWidth + spacing)).floor();
        if (columns < 2) columns = 2;
        if (columns > children.length) columns = children.length;
        // 避免“孤块”：如果按此列数排，最后一行只剩 1 个（左边 1 个、右边一大片空），
        // 就把列数减 1，让排布更均衡（如 4 个统计块 → 2×2 而不是 3+1）。
        while (columns > 2 && children.length % columns == 1) {
          columns--;
        }

        final rows = <Widget>[];
        for (var i = 0; i < children.length; i += columns) {
          final rowItems = <Widget>[];
          for (var c = 0; c < columns; c++) {
            final idx = i + c;
            if (c > 0) rowItems.add(SizedBox(width: spacing));
            if (idx < children.length) {
              // Expanded 均分：每块等宽，铺满整行。
              rowItems.add(Expanded(child: children[idx]));
            } else {
              // 末尾不足一行时用空白占位，保持前面块宽度一致。
              rowItems.add(const Expanded(child: SizedBox.shrink()));
            }
          }
          if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
          rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: rowItems));
        }
        return Column(mainAxisSize: MainAxisSize.min, children: rows);
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.eco_outlined,
    this.action,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 图标纯装饰，title/message 已经说完了，不给读屏添噪音。
          ExcludeSemantics(
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                // brandSubtle 就是「品牌浅底」，正是空态图标底的语义。
                color: context.palette.brandSubtle,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                color: context.palette.success,
                size: 34,
              ),
            ),
          ),
          const SizedBox(height: 18),
          // liveRegion：空态是「内容变了」的结果，读屏应主动播报，
          // 而不是等用户自己探索到。
          Semantics(
            liveRegion: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                message!,
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    );
  }
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.message = '正在准备今天的成长计划…'});
  final String message;

  @override
  Widget build(BuildContext context) {
    // liveRegion：页面进入加载态时主动播报，避免用户面对一片空白屏。
    return Center(
      child: Semantics(
        liveRegion: true,
        label: message,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 16),
            Text(message, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, this.onRetry, this.title = '加载失败'});
  final String message;
  final VoidCallback? onRetry;
  final String title;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      title: title,
      message: message,
      icon: Icons.cloud_off_rounded,
      action: onRetry == null
          ? null
          : FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 19),
              label: const Text('再试一次'),
            ),
    );
  }
}

class AsyncActionButton extends StatefulWidget {
  const AsyncActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = true,
    this.expand = false,
    this.color,
  });

  final String label;
  final Future<void> Function()? onPressed;
  final IconData? icon;
  final bool filled;
  final bool expand;
  final Color? color;

  @override
  State<AsyncActionButton> createState() => _AsyncActionButtonState();
}

class _AsyncActionButtonState extends State<AsyncActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.onPressed == null) return;
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (_busy) ...[
          SizedBox(
            width: 17,
            height: 17,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              // filled 时按钮底是 brandPrimary，必须用 onBrandPrimary；
              // outlined 时没有底色，直接用 brandPrimary。
              color: widget.filled
                  ? context.palette.onBrandPrimary
                  : context.palette.brandPrimary,
            ),
          ),
          const SizedBox(width: 9),
        ] else if (widget.icon != null) ...[
          Icon(widget.icon, size: 19),
          const SizedBox(width: 8),
        ],
        Text(widget.label),
      ],
    );
    final style = widget.color == null
        ? null
        : ButtonStyle(
            backgroundColor: WidgetStatePropertyAll(widget.color),
            foregroundColor: const WidgetStatePropertyAll(Colors.white),
          );
    // busy 态：按钮本身变为不可点，且用 liveRegion 主动播报「处理中」——
    // 否则视障用户点击后什么也听不到，会反复点。
    final semanticsLabel = _busy ? '${widget.label}，处理中' : widget.label;
    // 注意：`onPressed` 的传入/拦截逻辑保持原样，防重入全靠 _run 内部守卫，
    // 不改任何业务行为，只在上层加语义。
    final button = widget.filled
        ? FilledButton(
            onPressed: widget.onPressed == null ? null : _run,
            style: style,
            child: child,
          )
        : OutlinedButton(
            onPressed: widget.onPressed == null ? null : _run,
            style: style,
            child: child,
          );
    return SizedBox(
      width: widget.expand ? double.infinity : null,
      child: Semantics(
        container: true,
        button: true,
        enabled: widget.onPressed != null && !_busy,
        liveRegion: _busy,
        label: semanticsLabel,
        onTap: widget.onPressed == null || _busy ? null : _run,
        excludeSemantics: true,
        child: button,
      ),
    );
  }
}

/// 统一的「加载 / 错误 / 空 / 数据」四态渲染器。
///
/// 把各页自己手写的 `_loading/_error/_empty` 三件套收敛到一处，
/// 保证全站一致的 loading 文案、错误重试、空态样式。
///
/// 用法：
/// ```dart
/// AsyncView<List<Item>>(
///   loading: _loading,
///   error: _error,
///   isEmpty: _items.isEmpty,
///   onRetry: _load,
///   emptyTitle: '还没有内容',
///   emptyMessage: '去家长中心导入资源吧',
///   emptyAction: FilledButton(...),
///   builder: (context) => List(...),
/// );
/// ```
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.loading,
    required this.error,
    required this.isEmpty,
    required this.builder,
    this.onRetry,
    this.loadingMessage = '正在加载…',
    this.errorTitle = '加载失败',
    this.emptyTitle = '这里还是空的',
    this.emptyMessage,
    this.emptyIcon = Icons.eco_outlined,
    this.emptyAction,
    this.hasData = false,
  });

  final bool loading;
  final String? error;
  final bool isEmpty;
  final WidgetBuilder builder;
  final VoidCallback? onRetry;
  final String loadingMessage;
  final String errorTitle;
  final String emptyTitle;
  final String? emptyMessage;
  final IconData emptyIcon;
  final Widget? emptyAction;

  /// 当**已有数据**（如刷新/翻页）时，即使 loading 也不整块替换为骨架，
  /// 避免列表闪烁。仅当完全没数据时才展示 LoadingView。
  final bool hasData;

  @override
  Widget build(BuildContext context) {
    if (loading && !hasData) {
      return LoadingView(message: loadingMessage);
    }
    if (error != null && error!.isNotEmpty) {
      return ErrorView(title: errorTitle, message: error!, onRetry: onRetry);
    }
    if (isEmpty) {
      return EmptyState(
        title: emptyTitle,
        message: emptyMessage,
        icon: emptyIcon,
        action: emptyAction,
      );
    }
    return builder(context);
  }
}

/// 防重复提交门闩。
///
/// 取代各页手写的 `if (_busy) return; _busy = true; ... _busy = false;`，
/// 统一「执行中禁用 + 拒绝重入」。
///
/// 用法：
/// ```dart
/// final _guard = BusyGuard();
/// onPressed: () => _guard.run(() async { await doSomething(); });
/// // 需要读状态时： _guard.busy
/// ```
class BusyGuard {
  bool _busy = false;
  bool get busy => _busy;

  /// 已在执行则直接返回；否则执行 [action]，结束后复位。
  /// 返回是否真正执行了。
  Future<bool> run(Future<void> Function() action) async {
    if (_busy) return false;
    _busy = true;
    try {
      await action();
      return true;
    } finally {
      _busy = false;
    }
  }
}

class TvNavigationScope extends StatelessWidget {
  const TvNavigationScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(TraversalDirection.left),
        SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(TraversalDirection.right),
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DirectionalFocusIntent: DirectionalFocusAction(),
        },
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: child,
        ),
      ),
    );
  }
}

void showAppSnack(BuildContext context, String message, {bool error = false, bool long = false}) {
  // 成功给轻触感，失败给一次明显的警示触感——让「结果」不看屏也能感知。
  if (error) {
    HapticFeedback.mediumImpact();
  } else {
    HapticFeedback.selectionClick();
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  // SnackBar 的底色由 snackBarTheme 控制（深色下是 surfaceRaised）。
  // 图标色必须跟着底色走：浅色底上继续用珊瑚/青柠，深色底上改用
  // 语义 error / success，否则珊瑚色在深底上的对比度不够。
  final p = context.palette;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
              color: error
                  ? (p.isDark ? p.error : AppColors.coral)
                  : (p.isDark ? p.success : AppColors.lime),
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: Duration(seconds: long ? 6 : 3),
      ),
    );
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool dangerous = false,
}) async {
  final result = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancelLabel)),
        FilledButton(
          onPressed: () {
            // 危险操作（删除/清空）重触，普通确认轻触。
            dangerous ? HapticFeedback.heavyImpact() : HapticFeedback.selectionClick();
            Navigator.pop(context, true);
          },
          style: dangerous
              ? FilledButton.styleFrom(backgroundColor: context.palette.error)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

String friendlyError(Object error) {
  if (error is ApiException) return error.message;
  // 单机模式的播放拒绝异常结构一致（code / message / data），文案直接用。
  if (error is LocalPlayException) return error.message;
  // 其它底层异常（StateError / PlatformException / FileSystemException …）
  // 绝不把原文吐给用户（含 "Bad state:" 之类），原文进日志备用。
  debugPrint('[friendlyError] $error');
  return '出了点小问题，请稍后重试';
}

class WaveDivider extends StatelessWidget {
  const WaveDivider({super.key, this.color, this.height = 12});

  /// 波浪色。传 null（默认）时读 `context.palette.borderDefault`。
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    // 纯装饰分割线，读屏不需要知道它的存在。
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(double.infinity, height),
        painter: _WavePainter(color ?? context.palette.borderDefault),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final path = Path();
    final step = size.width / 8;
    path.moveTo(0, size.height / 2);
    for (var i = 0; i < 8; i++) {
      path.quadraticBezierTo(
        step * i + step / 2,
        i.isEven ? 0 : size.height,
        step * (i + 1),
        size.height / 2,
      );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) => oldDelegate.color != color;
}

class SparkleBackground extends StatelessWidget {
  const SparkleBackground({super.key, this.color, this.count = 7});

  /// 星光色。传 null（默认）时读 `context.palette.accent`。
  final Color? color;
  final int count;

  @override
  Widget build(BuildContext context) {
    // 背景星光纯装饰，命中测试与语义都屏蔽。
    return ExcludeSemantics(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _SparklePainter(color ?? context.palette.accent, count),
        ),
      ),
    );
  }
}

class _SparklePainter extends CustomPainter {
  _SparklePainter(this.color, this.count);
  final Color color;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7);
    final paint = Paint()..color = color.withValues(alpha: 0.42);
    for (var i = 0; i < count; i++) {
      final x = rnd.nextDouble() * size.width;
      final y = rnd.nextDouble() * size.height;
      final r = 2 + rnd.nextDouble() * 4;
      final path = Path()
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x + r * 0.2, y - r * 0.2, x + r, y)
        ..quadraticBezierTo(x + r * 0.2, y + r * 0.2, x, y + r)
        ..quadraticBezierTo(x - r * 0.2, y + r * 0.2, x - r, y)
        ..quadraticBezierTo(x - r * 0.2, y - r * 0.2, x, y - r);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklePainter oldDelegate) => oldDelegate.count != count;
}
