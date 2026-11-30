import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models_growth.dart';
import '../motion.dart';
import '../theme.dart';

/// 扭蛋机开蛋动画（阶段 1.1）。
///
/// 三段式：
///   1. 蛋摇晃（0–900ms）—— 蓄力感，摇晃幅度逐渐加大
///   2. 裂开闪光（900–1500ms）—— 光源从中心炸开，稀有度决定光的颜色与强度
///   3. 卡片弹出（1500–2000ms）—— 装饰 emoji 从蛋里升起、放大、落定
///
/// 稀有度分级（决定光效与震动）：
///   - 普通 common：柔和黄光，一次轻震
///   - 稀有 rare  ：蓝紫光 + 星点，两次中震
///   - 传说 epic  ：金橙光 + 旋转光环 + 粒子，长震
///
/// 全部用 AnimationController 自绘，不引第三方动画库。
class GachaRevealDialog extends StatefulWidget {
  const GachaRevealDialog({super.key, required this.result});

  final GachaPullResult result;

  @override
  State<GachaRevealDialog> createState() => _GachaRevealDialogState();
}

class _GachaRevealDialogState extends State<GachaRevealDialog>
    with TickerProviderStateMixin {
  late final AnimationController _shake;
  late final AnimationController _burst;
  late final AnimationController _rise;
  late final AnimationController _ring;

  @override
  void initState() {
    super.initState();
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _burst = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _rise = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _ring = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );

    // 播放启动挪到 didChangeDependencies：那里才能读 MediaQuery。
  }

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AnimationController 在 initState 里创建时读不到 MediaQuery，
    // 这里才能安全拿到 context.motion；系统设置变化时会被再次调用。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;

    if (reduce) {
      // 减少动效：
      //   _burst（爆闪）/ _rise（升起）是一次性入场 -> 直接到终态 1.0。
      //   注意 _rise 必须到 1.0：build 里用 `_rise.value < 0.05` 和 `_rise.value > 0`
      //   决定显示蛋还是显示抽到的装饰，停在 0 会把结果永久遮掉。
      //   _shake（揺蛋）停在 0：它只驱动「蛋左右摆动」的角度，
      //   value=0 时角度恰好为 0（静止、不歪），而 >0.05 会让蛋一直画在屏幕上。
      //   _ring 是装饰性旋转光环 -> 停掉（保持 value 0，直接不画）。
      _shake.value = 0.0;
      _burst.value = 1.0;
      _rise.value = 1.0;
      _ring.stop();
      // 把原本在 _play() 尾部才给的触感也补上：用户仍需要知道「抽到了」。
      _revealHaptic();
    } else {
      _play();
    }
  }

  /// 裂开瞬间的触感反馈（稀有度越高越重）。
  ///
  /// 触感不是动效，减少动效模式下仍然保留——它是「抽到了」的无障碍提示。
  void _revealHaptic() {
    switch (widget.result.decoration.rarity) {
      case 'epic':
        HapticFeedback.heavyImpact();
        break;
      case 'rare':
        HapticFeedback.mediumImpact();
        break;
      default:
        HapticFeedback.lightImpact();
    }
  }

  Future<void> _play() async {
    HapticFeedback.selectionClick();
    await _shake.forward();
    // 裂开的瞬间给不同强度的触感
    switch (widget.result.decoration.rarity) {
      case 'epic':
        HapticFeedback.heavyImpact();
        Future.delayed(const Duration(milliseconds: 120), () => HapticFeedback.heavyImpact());
        break;
      case 'rare':
        HapticFeedback.mediumImpact();
        Future.delayed(const Duration(milliseconds: 140), () => HapticFeedback.mediumImpact());
        break;
      default:
        HapticFeedback.lightImpact();
    }
    if (!mounted) return;
    _burst.forward();
    if (!mounted) return;
    _rise.forward();
    if (!mounted) return;
    // 只有稀有以上才转光环，普通不给太多视觉噪音。
    // 减少动效时 _ring 一律不转（装饰性旋转最容易引发前庭不适）。
    if (widget.result.decoration.rarity != 'common' && !_reduceMotion) {
      _ring.repeat();
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    _burst.dispose();
    _rise.dispose();
    _ring.dispose();
    super.dispose();
  }

  /// 稀有度对应的主色。
  Color get _auraColor => switch (widget.result.decoration.rarity) {
        'epic' => AppColors.rarityGold,
        'rare' => AppColors.rarityPurple,
        _ => const Color(0xFFFFD966),
      };

  @override
  Widget build(BuildContext context) {
    final d = widget.result.decoration;
    final isEpic = d.rarity == 'epic';
    final isRare = d.rarity == 'rare';

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      child: AnimatedBuilder(
        animation: Listenable.merge([_shake, _burst, _rise, _ring]),
        builder: (context, _) {
          return Container(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFFFDF8EC),
                  Color.lerp(Color(0xFFF2F6E9), _auraColor, 0.18)!,
                ],
              ),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: context.palette.borderDefault),
              boxShadow: [
                BoxShadow(
                  color: _auraColor.withValues(alpha: 0.35 * _burst.value),
                  blurRadius: 40 + 30 * _burst.value,
                  spreadRadius: 4 + 10 * _burst.value,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 190,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 第二段：爆闪背景
                      if (_burst.value > 0)
                        _BurstGlow(
                          progress: _burst.value,
                          color: _auraColor,
                          intensity: isEpic ? 1.0 : (isRare ? 0.75 : 0.5),
                        ),
                      // 传说级别的旋转光环
                      if (_ring.isAnimating || _ring.value > 0)
                        _RotatingRing(
                          progress: _ring.value,
                          color: _auraColor,
                          visible: _rise.value > 0.5,
                        ),
                      // 第一段：摇晃的蛋
                      if (_rise.value < 0.05)
                        _ShakingEgg(
                          progress: _shake.value,
                          burst: _burst.value,
                          color: _auraColor,
                        ),
                      // 第三段：升起的装饰
                      if (_rise.value > 0)
                        Transform.translate(
                          offset: Offset(0, 40 * (1 - Curves.easeOutBack.transform(_rise.value))),
                          child: Transform.scale(
                            scale: 0.4 + 0.9 * Curves.easeOutBack.transform(_rise.value),
                            child: Text(
                              d.emoji,
                              style: TextStyle(
                                fontSize: 76,
                                shadows: [
                                  Shadow(
                                    color: _auraColor.withValues(alpha: 0.6),
                                    blurRadius: 24 * _rise.value,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: 6),
                // 文字随卡片一起淡入
                Opacity(
                  opacity: Curves.easeIn.transform(_rise.value.clamp(0.0, 1.0)),
                  child: Column(
                    children: [
                      Text(
                        widget.result.isNew ? '抽到新装饰！' : '又抽到一个',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.palette.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        d.name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: context.palette.textPrimary,
                        ),
                      ),
                      SizedBox(height: 6),
                      _RarityPill(rarity: d.rarity, color: _auraColor, label: d.rarityLabel),
                      SizedBox(height: 12),
                      Text(
                        widget.result.isNew
                            ? '花费 ${widget.result.netCost} 成长币'
                            : '已拥有，返还 ${widget.result.refund} 币（实际花费 ${widget.result.netCost}）',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: context.palette.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      Navigator.pop(context);
                    },
                    child: const Text('收下'),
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

/// 摇晃中的蛋。progress 0→1 时摇晃幅度加大。
class _ShakingEgg extends StatelessWidget {
  const _ShakingEgg({
    required this.progress,
    required this.burst,
    required this.color,
  });

  final double progress;
  final double burst;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // 频率随进度加快，幅度也变大
    final freq = 6 + 14 * progress;
    final amp = 0.06 + 0.20 * progress;
    final angle = math.sin(progress * math.pi * freq) * amp;
    // 裂开时蛋往下沉一点，让位给升起的装饰
    final sink = 20 * burst;
    final scale = 1 - 0.25 * burst;

    return Transform.translate(
      offset: Offset(0, sink),
      child: Transform.rotate(
        angle: angle,
        child: Transform.scale(
          scale: scale.clamp(0.0, 1.0),
          child: Container(
            width: 110,
            height: 110,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppColors.celebrateSoft,
                  Color.lerp(AppColors.celebrateStrong, color, 0.4)!,
                ],
              ),
              borderRadius: BorderRadius.circular(55),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.3 + 0.4 * progress),
                  blurRadius: 20 + 20 * progress,
                  spreadRadius: 2 + 6 * progress,
                ),
              ],
            ),
            child: const Text('🥚', style: TextStyle(fontSize: 54)),
          ),
        ),
      ),
    );
  }
}

/// 裂开瞬间从中心炸开的光。
class _BurstGlow extends StatelessWidget {
  const _BurstGlow({
    required this.progress,
    required this.color,
    required this.intensity,
  });

  final double progress;
  final Color color;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final r = 40 + 110 * Curves.easeOut.transform(progress);
    final alpha = (1 - progress) * 0.75 * intensity;
    return Container(
      width: r * 2,
      height: r * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha.clamp(0.0, 1.0)),
            color.withValues(alpha: (alpha * 0.35).clamp(0.0, 1.0)),
            color.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
      ),
    );
  }
}

/// 稀有/传说级别的旋转光环 + 星点。
class _RotatingRing extends StatelessWidget {
  const _RotatingRing({
    required this.progress,
    required this.color,
    required this.visible,
  });

  final double progress;
  final Color color;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return SizedBox(
      width: 170,
      height: 170,
      child: CustomPaint(
        painter: _RingPainter(progress: progress, color: color),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;

    // 光环：一圈虚化的环
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = color.withValues(alpha: 0.45);
    canvas.drawCircle(center, radius, ringPaint);

    // 绕圈跑的 5 个星点
    final dotPaint = Paint()..color = color;
    for (var i = 0; i < 5; i++) {
      final t = (progress * 2 * math.pi) + (i * 2 * math.pi / 5);
      final x = center.dx + math.cos(t) * radius;
      final y = center.dy + math.sin(t) * radius;
      final pulse = 2.2 + 1.4 * math.sin(progress * 2 * math.pi * 3 + i);
      canvas.drawCircle(Offset(x, y), pulse, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.color != color;
}

/// 稀有度标签。
class _RarityPill extends StatelessWidget {
  const _RarityPill({
    required this.rarity,
    required this.color,
    required this.label,
  });

  final String rarity;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: rarity == 'common' ? context.palette.textSecondary : color,
        ),
      ),
    );
  }
}
