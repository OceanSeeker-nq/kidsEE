import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:sprout_family/screens/recorder_amplitude.dart';

/// B2 的盲区测试：录音音量统计。
///
/// 审计时发现「开口分」与声音完全无关 —— peak/silenceRatio 从未上传。
/// 这个测试锁住换算逻辑：大声和小声必须算出不同的 peak，
/// 一直不出声必须算出高的 silenceRatio。
void main() {
  group('音量统计（B2）', () {
    /// record 包的 Amplitude 不是 const 构造，统一用工厂。
    Amplitude frame(double db) => Amplitude(current: db, max: db);

    test('大声说话的 peak 明显高于小声嘟囔', () {
      final loud = AmplitudeStats.fromFrames(
        List.generate(20, (_) => frame(-12)),
      );
      final quiet = AmplitudeStats.fromFrames(
        List.generate(20, (_) => frame(-50)),
      );

      expect(loud.peak, isNotNull);
      expect(quiet.peak, isNotNull);
      expect(loud.peak!, greaterThan(quiet.peak!));
      expect(loud.peak!, greaterThan(0.9));
      expect(quiet.peak!, lessThan(0.2));
    });

    test('全程不出声的 silenceRatio 接近 1', () {
      final silent = AmplitudeStats.fromFrames(
        List.generate(30, (_) => frame(-58)),
      );
      expect(silent.silenceRatio, isNotNull);
      expect(silent.silenceRatio!, greaterThan(0.9));
    });

    test('一直在说的 silenceRatio 接近 0', () {
      final talking = AmplitudeStats.fromFrames(
        List.generate(30, (_) => frame(-12)),
      );
      expect(talking.silenceRatio, isNotNull);
      expect(talking.silenceRatio!, lessThan(0.1));
    });

    test('一半静音一半说话 → ratio 约 0.5', () {
      final frames = <Amplitude>[
        ...List.generate(10, (_) => frame(-58)),
        ...List.generate(10, (_) => frame(-12)),
      ];
      final stats = AmplitudeStats.fromFrames(frames);
      expect(stats.silenceRatio, isNotNull);
      expect(stats.silenceRatio!, closeTo(0.5, 0.05));
    });

    test('没有帧时不编造数值（返回 null，交给服务端中性分）', () {
      final empty = AmplitudeStats.fromFrames(const []);
      expect(empty.peak, isNull);
      expect(empty.silenceRatio, isNull);
    });

    test('非有限 dB 值被忽略，不污染统计', () {
      final stats = AmplitudeStats.fromFrames([
        frame(-12),
        frame(double.nan),
        frame(double.infinity),
      ]);
      expect(stats.peak, isNotNull);
      expect(stats.peak!.isFinite, isTrue);
    });

    test('normalize 把边界值夹在 0.08–1.0', () {
      expect(AmplitudeStats.normalize(-100), closeTo(0.08, 0.001));
      expect(AmplitudeStats.normalize(0), closeTo(1.0, 0.001));
    });
  });
}
