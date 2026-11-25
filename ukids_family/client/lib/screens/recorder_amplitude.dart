import 'package:record/record.dart';

/// 录音音量统计（B2）。
///
/// 从 `RecorderWidget` 里抽出来，有两个原因：
///   1. 换算逻辑（dB → 0–1、静音判定）必须能被单元测试锁住。
///      审计时发现「开口分」与声音无关，就是因为这段逻辑不存在。
///   2. 波形组件 `LiveWaveform` 和上传逻辑用的是同一套映射，
///      放在这里保证两边不会各写一份而慢慢跑偏。
class AmplitudeStats {
  const AmplitudeStats({this.peak, this.silenceRatio});

  /// 最响一瞬（0–1）。没收到任何帧时为 null。
  final double? peak;

  /// 静音帧占比（0–1）。没收到任何帧时为 null。
  final double? silenceRatio;

  /// 麦克风常见范围：-55 dB（安静）~ -10 dB（大声）。
  static const double quietDb = -55;
  static const double loudDb = -10;

  /// 低于这个值视为「几乎没声音」，与波形的「再大声一点」阈值一致。
  static const double silentLevel = 0.18;

  /// dB → 0–1。0.08 是底噪下限，保证柱子不会完全贴地。
  static double normalize(double db) {
    if (!db.isFinite) return 0.08;
    final t = ((db - quietDb) / (loudDb - quietDb)).clamp(0.0, 1.0);
    return 0.08 + t * 0.92;
  }

  /// 从一串振幅帧算出统计值。
  factory AmplitudeStats.fromFrames(Iterable<Amplitude> frames) {
    var count = 0;
    var silent = 0;
    var peak = 0.0;

    for (final amp in frames) {
      final db = amp.current;
      if (!db.isFinite) continue;
      final level = normalize(db);
      count++;
      if (level > peak) peak = level;
      if (level < silentLevel) silent++;
    }

    if (count == 0) return const AmplitudeStats();
    return AmplitudeStats(
      peak: peak,
      silenceRatio: (silent / count).clamp(0.0, 1.0),
    );
  }
}
