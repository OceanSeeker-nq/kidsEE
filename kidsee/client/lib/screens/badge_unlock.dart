import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models_growth.dart';
import '../theme.dart';

/// 徽章解锁弹窗（阶段 1.2）。
///
/// 孩子解锁成就的瞬间值得被「庆祝」一下：
///   - 徽章从中心旋入 + 放大（带 overshoot）
///   - 背后一圈辐射光线缓慢旋转
///   - 飘落的小星星
///   - 触感：一次中震 + 两次轻震
///
/// 多个徽章同时解锁时排队弹，不一次性塞给用户。
class BadgeUnlockDialog extends StatefulWidget {
  const BadgeUnlockDialog({
    super.key,
    required this.badge,
    this.remaining = 0,
  });

  final GrowthBadge badge;

  /// 后面还有几个待解锁（显示「还有 N 个」）
  final int remaining;

  @override
  State<BadgeUnlockDialog> createState() => _BadgeUnlockDialogState();
}

class _BadgeUnlockDialogState extends State<BadgeUnlockDialog>
    with TickerProviderStateMixin {
  late final AnimationController _enter;
  late final AnimationController _rays;
  late final AnimationController _sparkle;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _rays = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 6000),
    );
    _sparkle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    HapticFeedback.mediumImpact();
    _enter.forward();
    _rays.repeat();
    _sparkle.forward();
    Future.delayed(const Duration(milliseconds: 260), () {
      if (mounted) HapticFeedback.lightImpact();
    });
    Future.delayed(const Duration(milliseconds: 520), () {
      if (mounted) HapticFeedback.lightImpact();
    });
  }

  @override
  void dispose() {
    _enter.dispose();
    _rays.dispose();
    _sparkle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final badge = widget.badge;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40),
      child: AnimatedBuilder(
        animation: Listenable.merge([_enter, _rays, _sparkle]),
        builder: (context, _) {
          final t = _enter.value;
          final scale = 0.55 + 0.45 * Curves.elasticOut.transform(t);
          return Container(
            padding: const EdgeInsets.fromLTRB(24, 30, 24, 22),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFF9E8), Color(0xFFF2F6E9)],
              ),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: context.palette.accent.withValues(alpha: 0.5), width: 2),
              boxShadow: [
                BoxShadow(
                  color: context.palette.accent.withValues(alpha: 0.3 * t),
                  blurRadius: 40,
                  spreadRadius: 6,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 180,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 旋转的辐射光
                      CustomPaint(
                        size: Size(200, 200),
                        painter: _RayPainter(
                          progress: _rays.value,
                          color: context.palette.accent,
                          opacity: 0.35 * t,
                        ),
                      ),
                      // 飘落的小星星
                      CustomPaint(
                        size: const Size(220, 180),
                        painter: _SparklePainter(
                          progress: _sparkle.value,
                          color: AppColors.lime,
                        ),
                      ),
                      // 徽章本体
                      Transform.scale(
                        scale: scale,
                        child: Transform.rotate(
                          angle: (1 - t) * -0.5,
                          child: Container(
                            width: 110,
                            height: 110,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                colors: [
                                  context.palette.accent.withValues(alpha: 0.35),
                                  context.palette.brandSubtle.withValues(alpha: 0.15),
                                ],
                              ),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.palette.accent.withValues(alpha: 0.7),
                                width: 3,
                              ),
                            ),
                            child: Text(
                              badge.icon,
                              style: const TextStyle(fontSize: 54),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 4),
                Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  child: Column(
                    children: [
                      Text(
                        '解锁新徽章',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: context.palette.success,
                          letterSpacing: 2,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        badge.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w900,
                          color: context.palette.textPrimary,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        badge.description,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: context.palette.textSecondary),
                      ),
                      if (widget.remaining > 0) ...[
                        SizedBox(height: 8),
                        Text(
                          '还有 ${widget.remaining} 个徽章等着你',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.palette.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      Navigator.pop(context);
                    },
                    child: const Text('太棒了'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 缓慢旋转的辐射线。
class _RayPainter extends CustomPainter {
  _RayPainter({
    required this.progress,
    required this.color,
    required this.opacity,
  });

  final double progress;
  final Color color;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final paint = Paint()
      ..color = color.withValues(alpha: opacity.clamp(0.0, 1.0))
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    const count = 12;
    for (var i = 0; i < count; i++) {
      final angle = (progress * 2 * math.pi) + (i * 2 * math.pi / count);
      final inner = radius * 0.55;
      final outer = radius * (0.85 + 0.08 * math.sin(progress * 2 * math.pi * 2 + i));
      canvas.drawLine(
        center + Offset(math.cos(angle) * inner, math.sin(angle) * inner),
        center + Offset(math.cos(angle) * outer, math.sin(angle) * outer),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RayPainter old) =>
      old.progress != progress || old.opacity != opacity;
}

/// 飘落的小星星。
class _SparklePainter extends CustomPainter {
  _SparklePainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const count = 10;
    for (var i = 0; i < count; i++) {
      // 每个星星有不同的起始相位与速度
      final phase = (progress + i / count) % 1.0;
      final x = (i * 97 % 100) / 100 * size.width;
      final y = phase * size.height;
      final alpha = (1 - phase).clamp(0.0, 1.0) * 0.9;
      final r = 1.6 + 1.4 * math.sin(progress * 2 * math.pi * 4 + i);
      paint.color = color.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklePainter old) => old.progress != progress;
}
