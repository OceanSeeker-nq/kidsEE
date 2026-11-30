import 'dart:async';

import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../motion.dart';
import '../theme.dart';

/// 录音时的实时波形。
///
/// 用 `record` 的 `onAmplitudeChanged` 拿**真实音量**（dB），
/// 不再用正弦波“画”一个假波形 ——
/// 孩子大声说和小声说，波形必须真的不一样。
///
/// dB 换算：麦克风喊叫的 current 大约 -10 ~ -30，安静时 -50 ~ -60。
/// 把 [-55, -10] 线性映射到 [0.08, 1.0] 作为柱高。
///
/// 降级：如果拿不到音量流（某些平台/Web 不支持），
/// 退回一条低幅度的平线，并标注“示意”，不假装在响应。
class LiveWaveform extends StatefulWidget {
  const LiveWaveform({
    super.key,
    required this.active,
    required this.elapsed,
    this.recorder,
  });

  final bool active;
  final Duration elapsed;

  /// 传入正在录音的 recorder 才能拿到真实音量。
  /// 为 null 时退化为静态示意线。
  final AudioRecorder? recorder;

  @override
  State<LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<LiveWaveform> {
  static const int _barCount = 34;

  /// 最近 34 个真实音量（0–1），新的追加在末尾
  final List<double> _levels = List<double>.filled(_barCount, 0.0);
  StreamSubscription<Amplitude>? _ampSub;
  bool _hasRealAmplitude = false;

  @override
  void initState() {
    super.initState();
    if (widget.active && widget.recorder != null) {
      _listenAmplitude();
    }
  }

  @override
  void didUpdateWidget(covariant LiveWaveform old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      _listenAmplitude();
    } else if (!widget.active && old.active) {
      _ampSub?.cancel();
      _ampSub = null;
    }
  }

  void _listenAmplitude() {
    final recorder = widget.recorder;
    if (recorder == null) return;
    _ampSub?.cancel();
    try {
      _ampSub = recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((amp) {
        if (!mounted) return;
        setState(() {
          _hasRealAmplitude = true;
          _levels.removeAt(0);
          _levels.add(_normalize(amp.current));
        });
      }, onError: (Object _) {
        // 拿不到音量流，保持示意模式
      });
    } catch (_) {
      // 平台不支持，留着示意模式
    }
  }

  /// dB → 0–1。麦克风常见范围 -55（安静）~ -10（大声）。
  double _normalize(double db) {
    if (!db.isFinite) return 0.08;
    const quiet = -55.0;
    const loud = -10.0;
    final t = ((db - quiet) / (loud - quiet)).clamp(0.0, 1.0);
    return 0.08 + t * 0.92;
  }

  @override
  void dispose() {
    _ampSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 是不是一直没声音（用来提示“再大声一点”）
    final avg = _levels.reduce((a, b) => a + b) / _levels.length;
    final tooQuiet = _hasRealAmplitude && avg < 0.18;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: CustomPaint(
            painter: _WavePainter(
              levels: _levels,
              active: widget.active,
              hasReal: _hasRealAmplitude,
              tooQuiet: tooQuiet,
              // CustomPainter 拿不到 BuildContext，主题色由这里注入。
              quietColor: context.palette.error,
              realColor: context.palette.brandPrimary,
              placeholderColor: context.palette.textSecondary,
            ),
            size: Size.infinite,
          ),
        ),
        if (widget.active && !_hasRealAmplitude)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '波形示意（此设备拿不到实时音量）',
              style: TextStyle(
                fontSize: 10,
                color: context.palette.textSecondary,
              ),
            ),
          )
        else if (tooQuiet)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '再大声一点～',
              style: TextStyle(
                fontSize: 11,
                color: context.palette.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.levels,
    required this.active,
    required this.hasReal,
    required this.tooQuiet,
    required this.quietColor,
    required this.realColor,
    required this.placeholderColor,
  });

  final List<double> levels;
  final bool active;
  final bool hasReal;
  final bool tooQuiet;
  final Color quietColor;
  final Color realColor;
  final Color placeholderColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active) return;
    final mid = size.height / 2;
    final color = tooQuiet
        ? quietColor
        : (hasReal ? realColor : placeholderColor);
    final paint = Paint()
      ..color = color.withValues(alpha: hasReal ? 0.8 : 0.28)
      ..strokeCap = StrokeCap.round;

    final bars = levels.length;
    if (bars == 0) return;
    final barW = size.width / bars;

    for (var i = 0; i < bars; i++) {
      final amp = hasReal ? levels[i] : 0.16;
      final barH = (amp * size.height * 0.95).clamp(2.0, size.height);
      final x = barW * i + barW / 2;
      paint.strokeWidth = barW * 0.45;
      canvas.drawLine(
        Offset(x, mid - barH / 2),
        Offset(x, mid + barH / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.hasReal != hasReal ||
      old.tooQuiet != tooQuiet ||
      old.active != active ||
      !_listEquals(old.levels, levels);

  bool _listEquals(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// 星级评分。
///
/// ❗ 这是「**开口分**」，不是「发音准确度」。
/// 我们判断的是：有没有好好开口、语速是否匹配、有没有卡顿。
/// 读错词但语速音量正常也会拿到不错的分数 —— 这是有意如此，
/// 因为家庭版不接 ASR。UI 必须把这一点说清楚，不给家长假承诺。
///
/// 分数映射：>=90 → 3 星，>=75 → 2 星，>=60 → 1 星，<60 → 不显示空星，
/// 改为「再大声一点试试～」避免打击孩子。
class StarRating extends StatefulWidget {
  const StarRating({
    super.key,
    required this.score,
    this.showHint = true,
  });

  final int score;

  /// 是否在星星下方显示「这是开口分」的说明
  final bool showHint;

  static int starsFor(int score) {
    if (score >= 90) return 3;
    if (score >= 75) return 2;
    if (score >= 60) return 1;
    return 0;
  }

  @override
  State<StarRating> createState() => _StarRatingState();
}

class _StarRatingState extends State<StarRating>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;
  bool _reduceInitialized = false;

  @override
  void initState() {
    super.initState();
    // 原逻辑（必须在 initState 里开始，且只能有一次）：
    // didChangeDependencies 每遇 MediaQuery 变化都会再次进入，
    // 如果在里面无条件 forward 会重复触发弹星，而「从不 pump 帧」的
    // 测试场景下动画会卡在 0 —— 星星全变空心。
    _c.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 星星逐颗弹出是一次性庆祝动画。
    // 减少动效时直接到终态 1.0：三颗星星全部点亮（build 里 `local > 0` 才算亮，
    // 所以停在 0 会让星星永远是空心——孩子会以为自己没得分）。
    //
    // 非 reduce 时不重播：首次进入的 forward() 已在 initState 里发出，
    // 这里只管「系统设置刚变成 reduce」这一种情况。
    final reduce = context.motion.reduce;
    final changed = reduce != _reduceMotion;
    _reduceMotion = reduce;
    if (!changed) return;
    if (reduce) {
      _c.value = 1.0;
    } else if (_reduceInitialized) {
      // 从 reduce 恢复：重播一次入场（首次进入不走这里，避免与 initState 重复）。
      _c.forward(from: 0);
    }
    _reduceInitialized = true;
  }

  @override
  void didUpdateWidget(covariant StarRating old) {
    super.didUpdateWidget(old);
    if (old.score != widget.score) {
      if (_reduceMotion) {
        _c.value = 1.0;
      } else {
        _c.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final earned = StarRating.starsFor(widget.score);
    final p = context.palette;
    if (earned == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          '再大声一点试试～',
          style: TextStyle(fontSize: 14, color: p.textSecondary),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                final start = i * 0.18;
                final local = ((_c.value - start) / 0.3).clamp(0.0, 1.0);
                final pop = Curves.elasticOut.transform(local);
                final lit = i < earned && local > 0;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Transform.scale(
                    scale: lit ? 0.4 + 0.75 * pop : 0.75,
                    child: Icon(
                      lit ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 26,
                      color: lit
                          ? p.accent
                          : p.textSecondary.withValues(alpha: 0.3),
                    ),
                  ),
                );
              }),
            );
          },
        ),
        // 诚实标注：这不是发音准确度
        if (widget.showHint)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              '这是开口鼓励分，不是发音准确度',
              style: TextStyle(fontSize: 10, color: p.textSecondary),
            ),
          ),
      ],
    );
  }
}
