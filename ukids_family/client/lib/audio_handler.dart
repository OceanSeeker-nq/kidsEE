import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// 后台音频播放（阶段 C1）。
///
/// 为什么需要：
///   `video_player` 在 Android 上不会创建 MediaSession，
///   一旦 App 切到后台或锁屏，ExoPlayer 就被系统回收，声音断掉。
///   孩子听音频故事时关屏幕是常态，这必须在后台继续播。
///
/// 方案：
///   音频/只听模式改用 `just_audio` + `audio_service`。
///   `audio_service` 会起一个前台服务并注册 MediaSession，
///   锁屏/通知栏/耳机线控都能控制，系统也不会杀。
///
/// 与现有计费逻辑的关系：
///   播放时长上报仍由 PlayerScreen 的心跳负责（它按秒累计并上报服务端）。
///   这里只管「把声音放出来」和「通知栏显示」，不碰额度。
class SproutAudioHandler extends BaseAudioHandler with SeekHandler {
  SproutAudioHandler() {
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object e, StackTrace st) {
        debugPrint('[audio] playback error: $e');
      },
    );
    // 播完自动停（课程/故事都是单集，不做自动连播）
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        _player.pause();
        _player.seek(Duration.zero);
        playbackState.add(playbackState.value.copyWith(
          processingState: AudioProcessingState.completed,
          playing: false,
        ));
      }
    });
  }

  final AudioPlayer _player = AudioPlayer();

  AudioPlayer get player => _player;

  Duration get position => _player.position;
  Duration? get duration => _player.duration;
  bool get playing => _player.playing;

  /// 当前是否已经在放音频（用于 PlayerScreen 判断要不要接管）
  bool get isActive => _player.audioSource != null;

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  /// 载入并播放一条音频。
  ///
  /// [title] / [artist] / [coverUrl] 会显示在通知栏与锁屏。
  Future<void> load(
    String url, {
    required String title,
    String artist = '小芽成长',
    String? coverUrl,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
  }) async {
    mediaItem.add(
      MediaItem(
        id: url,
        title: title,
        artist: artist,
        artUri: coverUrl == null || coverUrl.isEmpty ? null : Uri.tryParse(coverUrl),
      ),
    );
    await _player.setUrl(url);
    if (initialPosition > Duration.zero) {
      await _player.seek(initialPosition);
    }
    if (autoPlay) await _player.play();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  Future<void> disposePlayer() async {
    await _player.dispose();
  }
}

/// 全局单例。播放器页面和后台服务共用同一个 handler。
///
/// 用 `AudioService.init` 创建，因为它需要注册到平台侧；
/// 其他情况（Web/桌面/测试）退化为普通实例，不影响功能。
class AudioHandlerHolder {
  static SproutAudioHandler? _handler;

  static SproutAudioHandler? get handler => _handler;

  /// 初始化后台音频。失败时返回 null，调用方应退回到 video_player 的音频。
  static Future<SproutAudioHandler?> init() async {
    if (_handler != null) return _handler;
    if (kIsWeb) return null;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return null;
    }
    try {
      _handler = await AudioService.init(
        builder: () => SproutAudioHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.family.sprout_family.playback',
          androidNotificationChannelName: '后台播放',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
      return _handler;
    } catch (e) {
      debugPrint('[audio] AudioService.init failed: $e');
      return null;
    }
  }
}
