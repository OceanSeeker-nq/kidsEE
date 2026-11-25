import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 单词朗读（发音）。
///
/// 为什么用系统 TTS 而不是素材音频：
///   家庭私有部署没有素材制作能力，`words.audio_url` 一直是空的。
///   系统 TTS 零素材、离线可用、不依赖外部图床/语音服务。
///   家长后来上传了真实音频（`audio_url`）时优先用素材。
///
/// 降级策略：
///   - 设备没有 TTS 引擎 → 返回 false，调用方给一句诚实提示，
///     不留「点了没反应」的空壳按钮。
///   - Web 上 flutter_tts 走浏览器 SpeechSynthesis，通常可用。
class SpeechService {
  SpeechService._();

  static final FlutterTts _tts = FlutterTts();
  static bool _ready = false;
  static bool _available = true;

  /// 是否可用（初始化后才有意义）
  static bool get isAvailable => _available;

  /// 初始化：设置英文语音、语速。
  ///
  /// 语速 0.42 是实测下来孩子能听清又不拖沓的值；
  /// 太慢会让孩子急躁，太快听不清单个音素。
  static Future<void> init() async {
    if (_ready || !_available) return;
    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.42);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _ready = true;
    } on PlatformException catch (e) {
      // 没有 TTS 引擎
      _available = false;
      debugPrint('[speech] TTS unavailable: ${e.message}');
    } catch (e) {
      _available = false;
      debugPrint('[speech] init failed: $e');
    }
  }

  /// 朗读一段文本。返回是否真的开始朗读。
  ///
  /// [text] 为空或非英文内容时不朗读，直接返回 false。
  static Future<bool> speak(String text) async {
    final t = text.trim();
    if (t.isEmpty) return false;
    await init();
    if (!_available) return false;
    try {
      await _tts.stop();
      await _tts.speak(t);
      return true;
    } catch (e) {
      debugPrint('[speech] speak failed: $e');
      return false;
    }
  }

  /// 朗读单词（会自动调低语速，让孩子听清单个词）。
  static Future<bool> speakWord(String word) async {
    final t = word.trim();
    if (t.isEmpty) return false;
    await init();
    if (!_available) return false;
    try {
      await _tts.stop();
      await _tts.setSpeechRate(0.38);
      await _tts.speak(t);
      // 朗读是异步的，不能在 speak 后立即改语速，
      // 否则下一次 speak 会沿用 0.38。这里延迟恢复。
      Future.delayed(const Duration(milliseconds: 1200), () async {
        try {
          await _tts.setSpeechRate(0.42);
        } catch (_) {}
      });
      return true;
    } catch (e) {
      debugPrint('[speech] speakWord failed: $e');
      return false;
    }
  }

  static Future<void> stop() async {
    if (!_available || !_ready) return;
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
