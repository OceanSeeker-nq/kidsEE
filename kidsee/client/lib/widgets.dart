import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'errors.dart';
import 'local/local_app.dart';
import 'media_url.dart';
import 'theme.dart';

class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.child, this.padded = true, this.maxWidth = 1440});

  final Widget child;
  final bool padded;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFDF8EC), Color(0xFFF7F1E3), Color(0xFFF2F6E9)],
        ),
      ),
      child: Stack(
        children: [
          const Positioned(
            top: -160,
            right: -100,
            child: _Blob(size: 420, color: Color(0x33F7C357)),
          ),
          const Positioned(
            bottom: -180,
            left: -130,
            child: _Blob(size: 460, color: Color(0x2E93C47D)),
          ),
          const Positioned(
            top: 220,
            left: -160,
            child: _Blob(size: 300, color: Color(0x22A8D6D6)),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final horizontal = constraints.maxWidth > 760 ? 40.0 : 18.0;
                final content = ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: child,
                );
                return Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: padded ? horizontal : 0),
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
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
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
    final textColor = light ? Colors.white : AppColors.ink;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.28),
            boxShadow: [
              BoxShadow(
                color: AppColors.ink.withValues(alpha: 0.10),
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
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Border? border;
  final double radius;
  final VoidCallback? onTap;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? AppColors.paper,
        borderRadius: BorderRadius.circular(radius),
        border: border ?? Border.all(color: AppColors.line.withValues(alpha: 0.8)),
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: AppColors.ink.withValues(alpha: 0.045),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: child,
    );
    if (onTap == null) return content;
    return TvFocus(borderRadius: radius, onTap: onTap, child: content);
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
    this.focusColor = AppColors.sun,
    this.scale = 1.012,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// 长按（触摸端）或遥控长按。用于「长按删除」这类隐性操作。
  final VoidCallback? onLongPress;
  final double borderRadius;
  final bool autofocus;
  final Color focusColor;
  final double scale;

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
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      enabled: widget.onTap != null || widget.onLongPress != null,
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
        scale: _focused ? widget.scale : (_pressed ? 0.97 : 1),
        duration: const Duration(milliseconds: 120),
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
            splashColor: widget.focusColor.withValues(alpha: 0.12),
            highlightColor: widget.focusColor.withValues(alpha: 0.06),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: _focused ? widget.focusColor : Colors.transparent,
                  width: _focused ? 3 : 3,
                ),
                boxShadow: _focused
                    ? [
                        BoxShadow(
                          color: widget.focusColor.withValues(alpha: 0.45),
                          blurRadius: 22,
                          spreadRadius: 2,
                        ),
                      ]
                    : _hovered
                        ? [
                            BoxShadow(
                              color: AppColors.ink.withValues(alpha: 0.10),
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
  });

  final String url;
  final double? width;
  final double? height;
  final double radius;
  final BoxFit fit;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final resolved = absoluteMediaUrl(url);
    return ClipRRect(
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
  }

  Widget _placeholder(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE9DCC1), Color(0xFFCFE3CC)],
        ),
      ),
      child: Center(
        child: Icon(
          icon ?? Icons.image_rounded,
          color: Colors.white.withValues(alpha: 0.75),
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
                color: AppColors.forest,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: AppColors.sun, size: 19),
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
    this.color = AppColors.forest,
    this.background,
    this.icon,
    this.compact = false,
    this.border,
  });

  final String label;
  final Color color;
  final Color? background;
  final IconData? icon;
  final bool compact;
  final Border? border;

  @override
  Widget build(BuildContext context) {
    // 实现要点（踩过的坑）：
    //  Row(mainAxisSize.min) + Flexible 会让 Flexible 拿到 0 可用宽度，
    //  Flutter 会报 “overflowed by 99xxx pixels”。
    //  正确写法：Row 用 max（铺满给定宽度），外层用 IntrinsicWidth 包一层
    //  让 Pill 整体收缩到内容宽度，同时保留 ellipsis 能力。
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: compact ? 13 : 15, color: color),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              color: color,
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
        color: background ?? color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
        border: border,
      ),
      child: content,
    );
  }
}

class AppProgressBar extends StatelessWidget {
  const AppProgressBar({
    super.key,
    required this.value,
    this.color = AppColors.moss,
    this.background = AppColors.line,
    this.height = 8,
    this.radius = 99,
  });

  final double value;
  final Color color;
  final Color background;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: background),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [color.withValues(alpha: 0.82), color],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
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
    this.color = AppColors.moss,
    this.track = AppColors.line,
  });

  final double value;
  final Widget child;
  final double size;
  final double stroke;
  final Color color;
  final Color track;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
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
              backgroundColor: track,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.value,
    required this.label,
    this.icon,
    this.color = AppColors.forest,
    this.compact = false,
  });

  final String value;
  final String label;
  final IconData? icon;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16, vertical: compact ? 10 : 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.075),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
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
      ),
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
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: AppColors.lime.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.moss, size: 34),
          ),
          const SizedBox(height: 18),
          Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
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
    return Center(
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
              color: widget.filled ? Colors.white : AppColors.forest,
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
    if (widget.filled) {
      return SizedBox(
        width: widget.expand ? double.infinity : null,
        child: FilledButton(
          onPressed: widget.onPressed == null ? null : _run,
          style: style,
          child: child,
        ),
      );
    }
    return SizedBox(
      width: widget.expand ? double.infinity : null,
      child: OutlinedButton(
        onPressed: widget.onPressed == null ? null : _run,
        style: style,
        child: child,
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
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
              color: error ? AppColors.coral : AppColors.lime,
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
  final result = await showDialog<bool>(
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
          style: dangerous ? FilledButton.styleFrom(backgroundColor: AppColors.coral) : null,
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
  const WaveDivider({super.key, this.color = AppColors.line, this.height = 12});
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(double.infinity, height),
      painter: _WavePainter(color),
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
  const SparkleBackground({super.key, this.color = AppColors.sun, this.count = 7});
  final Color color;
  final int count;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(painter: _SparklePainter(color, count)),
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
