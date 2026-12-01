import 'package:better_player/better_player.dart';
import 'package:flutter/material.dart';

/// 项目内统一的 better_player 入口。
///
/// 播放器页面自己画控制条、字幕和进度条，所以这里把 better_player 自带的
/// 控件全部关掉；生命周期也由页面自己管（切后台暂停、只听模式切后台音频），
/// 避免两套逻辑互相打架。
const betterPlayerControlsConfiguration = BetterPlayerControlsConfiguration(
  showControls: false,
  showControlsOnInitialize: false,
  enableOverflowMenu: false,
  enableProgressBar: false,
  enableProgressBarDrag: false,
  enableProgressText: false,
  enablePlayPause: false,
  enableSkips: false,
  enableMute: false,
  enableFullscreen: false,
  enablePip: false,
  enableSubtitles: false,
  enableQualities: false,
  enableAudioTracks: false,
  enablePlaybackSpeed: false,
  enableRetry: false,
);

/// 创建一个绑定数据源的 better_player 控制器。
///
/// [isFile] 为 true 时用本地文件源（离线下载），否则用网络源（含 m3u8）。
/// [onEvent] 通过 configuration 注入，保证初始化事件不会漏接。
BetterPlayerController createBetterPlayerController(
  String url, {
  required bool isFile,
  Duration? startAt,
  bool autoPlay = false,
  bool looping = false,
  bool handleLifecycle = false,
  void Function(BetterPlayerEvent)? onEvent,
}) {
  final path = url.split('?').first.toLowerCase();
  final isHls = path.endsWith('.m3u8');

  return BetterPlayerController(
    BetterPlayerConfiguration(
      autoPlay: autoPlay,
      looping: looping,
      startAt: startAt,
      aspectRatio: 16 / 9,
      fit: BoxFit.contain,
      controlsConfiguration: betterPlayerControlsConfiguration,
      // 页面自己负责 dispose，避免 BetterPlayer widget 卸载时把 controller 提前释放。
      autoDispose: false,
      handleLifecycle: handleLifecycle,
      eventListener: onEvent == null ? null : (event) => onEvent(event),
    ),
    betterPlayerDataSource: BetterPlayerDataSource(
      isFile ? BetterPlayerDataSourceType.file : BetterPlayerDataSourceType.network,
      url,
      videoFormat: isHls ? BetterPlayerVideoFormat.hls : null,
      // 字幕/清晰度/音轨都由本项目自己的设置面板管理，关掉 ASMS 自动解析，
      // 免得 HLS 多码流时被 better_player 私下换轨。
      useAsmsSubtitles: false,
      useAsmsTracks: false,
      useAsmsAudioTracks: false,
    ),
  );
}

/// 把 better_player 内部视频状态收拢成项目里好用的读取器。
///
/// 不直接暴露底层 `videoPlayerController`，调用方只依赖这些语义化 getter，
/// 以后换实现也不用改播放器页面。
extension BetterPlayerStateReader on BetterPlayerController {
  bool get isReady => videoPlayerController?.value.initialized ?? false;

  bool get isPlayingNow => isReady && (videoPlayerController?.value.isPlaying ?? false);

  bool get isBufferingNow => isReady && (videoPlayerController?.value.isBuffering ?? false);

  bool get hasErrorNow => videoPlayerController?.value.hasError ?? false;

  String? get errorDescription => videoPlayerController?.value.errorDescription;

  Duration get currentPosition => videoPlayerController?.value.position ?? Duration.zero;

  Duration get totalDuration => videoPlayerController?.value.duration ?? Duration.zero;

  double get videoAspectRatio {
    final value = videoPlayerController?.value.aspectRatio ?? 0;
    return value > 0 ? value : 16 / 9;
  }
}
