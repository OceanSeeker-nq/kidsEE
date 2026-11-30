import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion.dart';
import '../theme.dart';

/// 单词卡答对/答错的即时反馈（阶段 1.4）。
///
/// 答对：
///   - 从点击位置飞出 8 颗星星，向上散开再落下
///   - 中间弹出「太棒了！」，连击 ≥3 时改为「连续 N 个！」
///   - 连击 ≥5 追加「🔥 状态正好」鼓励
///
/// 答错：
///   - 轻震 + 「再试试～」，不用「错了」这类打击性文案
///
/// 全部走 Overlay，不占布局、不挡点击。
class WordFeedback {
  WordFeedback._();

  static void showCorrect(BuildContext context, {int combo = 0, Offset? origin}) {
    HapticFeedback.mediumImpact();
    if (combo >= 3) {
      Future.delayed(const Duration(milliseconds: 90), () => HapticFeedback.lightImpact());
    }
    _insert(context, (_) => _CorrectFeedback(combo: combo, origin: origin));
  }

  static void showRetry(BuildContext context) {
    HapticFeedback.lightImpact();
    _insert(context, (_) => const _RetryFeedback());
  }

  static void _insert(BuildContext context, Widget Function(BuildContext) builder) {
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _AutoLifetime(
        onDone: () {
          if (entry.mounted) entry.remove();
        },
        builder: builder,
      ),
    );
    overlay.insert(entry);
  }
}

/// 给反馈组件一个 1100ms 的生命周期，到点自动移除。
class _AutoLifetime extends StatefulWidget {
  const _AutoLifetime({required this.builder, required this.onDone});

  final Widget Function(BuildContext) builder;
  final VoidCallback onDone;

  @override
  State<_AutoLifetime> createState() => _AutoLifetimeState();
}

class _AutoLifetimeState extends State<_AutoLifetime> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 这个控制器**同时承担动画和生命周期**：`forward()` 的 whenComplete
    // 是删除 OverlayEntry 的唯一入口。所以减少动效时**不能**直接停掉，
    // 否则反馈层永远留在屏幕上、遮住整个单词卡。
    // 正确做法：照样跑完，只是时长为零（瞬间到终态 1.0，再瞬间触发完成回调）。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      // 先把内容画成终态（t = 1 时星星已飞完、文字完全不透明），
      // 再立即结束它——用户看到一帧完整的「太棒了！」然后它自己消失。
      _c.duration = Duration.zero;
      _c.forward(from: 0).whenComplete(widget.onDone);
    } else {
      _c.duration = const Duration(milliseconds: 1100);
      _c.forward(from: 0).whenComplete(widget.onDone);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => _FeedbackScope(t: _c.value, child: widget.builder(context)),
      ),
    );
  }
}

/// 把动画进度通过 InheritedWidget 传下去，避免每个子组件都自己订阅。
class _FeedbackScope extends InheritedWidget {
  const _FeedbackScope({required this.t, required super.child});

  final double t;

  static double of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_FeedbackScope>();
    return scope?.t ?? 0;
  }

  @override
  bool updateShouldNotify(_FeedbackScope old) => old.t != t;
}

/// 答对：星星飞散 + 大字。
class _CorrectFeedback extends StatelessWidget {
  const _CorrectFeedback({required this.combo, this.origin});

  final int combo;
  final Offset? origin;

  @override
  Widget build(BuildContext context) {
    final t = _FeedbackScope.of(context);
    final size = MediaQuery.sizeOf(context);
    final center = origin ?? Offset(size.width / 2, size.height * 0.42);

    // 最后 30% 淡出
    final fade = t < 0.7 ? 1.0 : (1 - (t - 0.7) / 0.3).clamp(0.0, 1.0);
    // 大字弹入
    final popT = Curves.elasticOut.transform((t / 0.35).clamp(0.0, 1.0));
    // 减少动效：不走弹性缩放（弹性回弹最易引发前庭不适），
    // 直接用静态缩放 1.0，文字保持正常大小出现。
    final scale = context.motion.scale(0.5 + 0.7 * popT);
    final fontSize = combo >= 5 ? 32.0 : (combo >= 3 ? 28.0 : 25.0);
    final p = context.palette;

    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            // 星星是**庆祝动画**（内容语义例外），保持固定的阳光黄/青柠，
            // 深浅主题共用，不做语义映射。
            painter: _StarPainter(progress: t, center: center, fade: fade),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: center.dy - 60,
          child: Opacity(
            opacity: fade,
            child: Transform.translate(
              offset: Offset(0, -30 * Curves.easeOut.transform(t)),
              child: Transform.scale(
                scale: scale,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                      decoration: BoxDecoration(
                        color: p.brandPrimary,
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: [
                          BoxShadow(
                            color: p.brandPrimary.withValues(alpha: 0.4),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Text(
                        combo >= 3 ? '连续 $combo 个！' : '太棒了！',
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: FontWeight.w900,
                          color: p.onBrandPrimary,
                        ),
                      ),
                    ),
                    if (combo >= 5) ...[
                      const SizedBox(height: 8),
                      Text(
                        '🔥 状态正好',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          // 深色下珊瑚色对比度不足，改用语义 error 的亮色调。
                          color: p.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StarPainter extends CustomPainter {
  _StarPainter({
    required this.progress,
    required this.center,
    required this.fade,
  });

  final double progress;
  final Offset center;
  final double fade;

  @override
  void paint(Canvas canvas, Size size) {
    const count = 8;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final angle = (i * 2 * math.pi / count) - math.pi / 2;
      final speed = 90.0 + (i % 3) * 40;
      final dx = math.cos(angle) * speed * progress;
      final dy = math.sin(angle) * speed * progress + 160 * progress * progress;
      final pos = center + Offset(dx, dy);
      final alpha = (fade * (1 - progress * 0.5)).clamp(0.0, 1.0);
      paint.color = (i % 2 == 0 ? AppColors.sun : AppColors.lime).withValues(alpha: alpha);

      final r = (7 - progress * 4).clamp(2.0, 8.0);
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;
      for (var k = 0; k < 4; k++) {
        final a = k * math.pi / 2 + progress * 3;
        canvas.drawLine(
          pos,
          pos + Offset(math.cos(a) * r * 1.8, math.sin(a) * r * 1.8),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StarPainter old) =>
      old.progress != progress || old.center != center;
}

/// 答错：温和的「再试试」。
class _RetryFeedback extends StatelessWidget {
  const _RetryFeedback();

  @override
  Widget build(BuildContext context) {
    final t = _FeedbackScope.of(context);
    final size = MediaQuery.sizeOf(context);
    final fade = t < 0.6 ? 1.0 : (1 - (t - 0.6) / 0.4).clamp(0.0, 1.0);
    return Positioned(
      left: 0,
      right: 0,
      top: size.height * 0.42,
      child: Opacity(
        opacity: fade,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: context.palette.error.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(99),
            ),
            child: const Text(
              '再试试～',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
