import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:better_player/better_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../audio_handler.dart';
import '../better_player_adapter.dart';
import '../downloads.dart';
import '../local/local_app.dart';
import '../local/local_mode.dart';
import '../local/local_time.dart';
import '../m3u8.dart';
import '../models.dart';
import '../models_growth.dart';
import '../models_media.dart';
import '../motion.dart';
import '../parent_gate.dart';
import '../playback_error.dart';
import '../speech.dart';
import '../subtitles.dart';
import '../theme.dart';
import '../ukids_child_theme.dart';
import '../widgets.dart';
import 'badge_unlock.dart';
import 'dubbing_screen.dart';
import 'point_word_bubble.dart';

/// P2：字幕四档。家长不需要理解“轨道”，只需要选“中/英/双语/关”。
enum SubtitleMode { chinese, english, bilingual, off }

Future<void> openPlayer(
  BuildContext context, {
  required String profileId,
  required String episodeId,
  String? taskId,
  String? mediaType,
  String? title,
  List<Episode>? queue,
}) async {
  await Navigator.of(context).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PlayerScreen(
        profileId: profileId,
        episodeId: episodeId,
        taskId: taskId,
        mediaType: mediaType,
        titleHint: title,
        queue: queue,
      ),
    ),
  );
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.profileId,
    required this.episodeId,
    this.taskId,
    this.mediaType,
    this.titleHint,
    this.queue,
  });

  final String profileId;
  final String episodeId;
  final String? taskId;
  final String? mediaType;
  final String? titleHint;
  final List<Episode>? queue;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  late String _episodeId = widget.episodeId;
  String? _taskId;
  String? _sessionId;
  String? _mediaUrl;
  String _mediaType = 'video';
  String _title = '';
  String _contentId = '';
  String _coverUrl = '';
  int _durationSec = 0;

  BetterPlayerController? _controller;

  /// better_player 的状态由事件驱动，这里缓存一份供 UI / 心跳读取。
  /// 这样进度条、字幕、计时都不再依赖 video_player 的 value。
  int _playerPositionMs = 0;
  int _playerDurationMs = 0;
  bool _playerPlaying = false;
  bool _playerBuffering = false;
  String? _playerError;
  Completer<void>? _readyCompleter;
  void Function(BetterPlayerEvent)? _eventListener;

  /// 阶段 C1：后台音频 handler（音频内容/只听模式用）
  SproutAudioHandler? _audioHandler;
  Timer? _ticker;
  int _tickCount = 0;
  int _pendingSec = 0;
  int _seq = 0;
  int _lastKnownPosition = 0;
  bool _beating = false;
  bool _authorizing = true;
  bool _initializing = false;
  bool _locked = false;
  String? _lockReason;
  bool _completionShown = false;
  bool _exiting = false;
  bool _allowPop = false;
  bool _needsGesture = false;
  bool _taskBadge = false;
  double _speed = 1.0;
  // 控制条显隐：单击切换；播放中无操作 3.5s 自动淡出。
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;
  // 画面填充模式：false=保持比例（可能黑边），true=裁剪填满。
  bool _fillScreen = false;
  // 双击 seek 的一次性视觉提示（“+10s / -10s”）。
  String? _seekHint;
  Timer? _seekHintTimer;
  Quota? _quota;
  String? _error;
  Map<String, dynamic>? _authErrorData;
  String? _syncWarning;
  List<Episode> _queue = const [];
  int _queueIndex = -1;

  List<SubtitleTrack> _subtitleTracks = const [];
  List<SubtitleCue> _cues = const [];
  SubtitleTrack? _activeSubtitle;
  bool _subtitlesOn = false;

  /// P2：字幕四档（中 / 英 / 双语 / 无）。
  /// 所有轨道 cue 已合并在 [_cues]，渲染时按档位用 [SubtitleCue.textFor] 取行。
  SubtitleMode _subtitleMode = SubtitleMode.off;
  bool _allowSubtitleToggle = true;
  bool _autoplayNext = false;
  double _defaultSpeed = 1.0;
  int _repeatMode = 0; // 0 off, 1 all, 2 one
  bool _shuffle = false;
  String _subtitleLang = '';
  bool _skipIntro = true;
  bool _skipOutro = true;
  bool _audioOnly = false;

  /// 收藏状态（当前这集所属内容是否已收藏）。
  bool _favorited = false;

  /// 是否已下载（本集离线文件是否就绪）。
  bool _downloaded = false;

  /// 「更多」面板里当前选中的画质。
  String _panelQuality = '';

  /// 「更多」面板里的倍速档位（0.5–1.2）。
  double _panelSpeed = 1.0;

  /// 阶段 1.6：本集的点读词（带 atSec）
  List<Map<String, dynamic>> _pointWords = [];

  /// 当前正在展示的词气泡（null = 不显示）
  Map<String, dynamic>? _activePointWord;

  /// 已经点开/关掉的词，避免反复弹
  final Set<String> _dismissedPointWords = {};

  /// 阶段 2.5：看完动画后推荐的配套音频
  ContentItem? _relatedAudio;

  /// P2：推荐理由（例如「该复习一下了」），让推荐不显得突兀
  String _relatedReason = '';

  /// 阶段 2.1：本次播放是否走本地已下载文件
  bool _playingLocalFile = false;
  String? _localFilePath;

  /// 修复：徽章弹窗是否正在显示（防止心跳重复触发叠多个）
  bool _badgesShowing = false;
  // 阶段 2：多音轨 / 清晰度 / 线路
  PlaybackOptions _mediaOptions = PlaybackOptions.empty;
  String _selectedTrack = '';
  String _selectedQuality = '';
  int _selectedLineNo = 1;
  int _introEndSec = 0;
  int _outroStartSec = 0;
  bool _outroHandled = false;
  int _sleepRemainingSec = 0;
  Timer? _autoNextTimer;
  int _autoNextRemaining = 0;
  final math.Random _random = math.Random();

  bool get _isAudio => _mediaType == 'audio';

  /// 统一播放状态：后台音频优先，否则看 better_player。
  bool get _playing {
    final handler = _audioHandler;
    if (handler != null) return handler.playing;
    return _playerPlaying;
  }

  /// 统一当前位置（秒）。
  int get _positionSec {
    final handler = _audioHandler;
    if (handler != null) return handler.position.inSeconds;
    final controller = _controller;
    if (controller != null && controller.isReady) {
      _lastKnownPosition = controller.currentPosition.inSeconds;
    }
    return _lastKnownPosition;
  }

  /// 统一总时长（秒）。
  int get _durationSecSafe {
    final handler = _audioHandler;
    if (handler != null) {
      final d = handler.duration?.inSeconds ?? 0;
      if (d > 0) return d;
    }
    if (_playerDurationMs > 0) return _playerDurationMs ~/ 1000;
    return _durationSec;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _taskId = widget.taskId;
    _mediaType = widget.mediaType ?? 'video';
    _title = widget.titleHint ?? '';
    _enterImmersive();
    _scheduleHideControls();
    _prepare();
  }

  /// 进入播放器：视频默认横屏 + 沉浸式隐藏系统栏；音频不强制横屏。
  void _enterImmersive() {
    if (_mediaType == 'audio') {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      return;
    }
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// 退出播放器：回到儿童模式的状态 —— 横屏 + 沉浸式。
  ///
  /// 这里以前恢复的是「四方向可旋转」，系统一放开就立刻转回竖屏，
  /// 于是从播放页返回今日页会变成竖屏。儿童模式全程锁横屏，
  /// 播放页本身也是横屏进入的，退出时就必须还原成横屏，不能解锁。
  void _exitImmersive() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// 播放中无操作 3.5s 后自动隐藏控制条；暂停/锁屏时不隐藏。
  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!_playing || _locked || _completionShown) return;
    _hideControlsTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted && _playing) setState(() => _controlsVisible = false);
    });
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHideControls();
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHideControls();
  }

  /// 双击左右半屏快进 / 快退 10s，并弹出一次性提示。
  void _doubleTapSeek({required bool forward}) {
    if (_locked || _audioOnly) return;
    _seekRelative(forward ? 10 : -10, keepControls: false);
    HapticFeedback.selectionClick();
    _seekHintTimer?.cancel();
    setState(() => _seekHint = forward ? '快进 10 秒' : '快退 10 秒');
    _seekHintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _seekHint = null);
    });
  }

  Future<void> _prepare() async {
    try {
      final data = await (await localApp(
        context,
      )).settings.profileSettings(widget.profileId);
      final settings = Map<String, dynamic>.from(
        data['settings'] as Map? ?? {},
      );
      _autoplayNext = _flag(settings['autoplay_next']);
      _subtitlesOn = _flag(settings['show_subtitles']);
      _allowSubtitleToggle = settings['allow_subtitle_toggle'] == null
          ? true
          : _flag(settings['allow_subtitle_toggle']);
      _defaultSpeed = _speedValue(settings['default_speed']);
      _speed = _defaultSpeed;
      _panelSpeed = _speed;
      _repeatMode = _repeatValue(settings['repeat_mode']);
      _subtitleLang = '${settings['subtitle_lang'] ?? ''}';
      _skipIntro = settings['skip_intro'] == null
          ? true
          : _flag(settings['skip_intro']);
      _skipOutro = settings['skip_outro'] == null
          ? true
          : _flag(settings['skip_outro']);
    } catch (_) {
      // Preferences are optional; playback should still work.
    }
    if (mounted) await _authorize();
  }

  bool _flag(dynamic value) =>
      value == true ||
      value == 1 ||
      value == '1' ||
      value == 'true' ||
      value == 'on';

  /// 阶段 2：加载剧集的线路/清晰度/音轨选项。
  ///
  /// 数据源分两级：
  ///   1. `episode_media`（家长显式挂的多版本：多音轨 / 多线路 / 多清晰度）
  ///   2. 若 1 为空，且媒体本身是 m3u8 master playlist（内含多条
  ///      `#EXT-X-STREAM-INF`）→ 把它的码率变体当作「清晰度」。
  ///
  /// 单码率 m3u8 / mp4 两种情况都不会出菜单，静默退化为单轨播放。
  Future<void> _loadMediaOptions() async {
    if (_episodeId.isEmpty) return;
    try {
      // 1. 先看本地多版本媒体表。
      final data = await (await LocalApp.instance()).media.playbackOptions(
        _episodeId,
      );
      var opts = PlaybackOptions.fromJson(
        Map<String, dynamic>.from(data['options'] as Map? ?? {}),
      );

      // 2. 表里没有多版本时，尝试从 m3u8 自身的码率变体派生「清晰度」。
      if (opts.lines.isEmpty) {
        final fromM3u8 = await _mediaOptionsFromM3u8();
        if (fromM3u8 != null) opts = fromM3u8;
      }

      if (!mounted) return;
      setState(() {
        _mediaOptions = opts;
        if (opts.lines.isNotEmpty) {
          _selectedLineNo = opts.lines.first.no;
          final qs = opts.lines.first.qualities;
          _selectedQuality = qs.isNotEmpty ? qs.first.quality : '';
        }
        if (opts.audioTracks.isNotEmpty) {
          _selectedTrack = opts.audioTracks.first.code;
        }
        // 「更多」面板的画质默认同步到当前选中画质。
        _panelQuality = _selectedQuality;
      });
    } catch (_) {
      // 多版本是可选的，拉不到就用默认单轨
    }
  }

  /// 拉取当前内容是否已收藏，用于「更多」面板的心形按钮初始态。
  Future<void> _loadFavoriteState() async {
    if (_contentId.isEmpty) return;
    try {
      final favorited = await (await LocalApp.instance()).favorites.isFavorite(
        widget.profileId,
        _contentId,
      );
      if (!mounted) return;
      setState(() => _favorited = favorited);
    } catch (_) {
      /* 收藏状态查不到不阻塞播放 */
    }
  }

  /// 当前媒体是 m3u8 master playlist 时，把它解析成「一条线路 + 若干清晰度」。
  ///
  /// 不是 m3u8、或只有一个码率返回 null（=无需切换）。
  Future<PlaybackOptions?> _mediaOptionsFromM3u8() async {
    final url = _mediaUrl;
    if (url == null || url.isEmpty) return null;
    final lower = url.split('?').first.toLowerCase();
    if (!lower.endsWith('.m3u8')) return null;

    final text = await _readM3u8Text(url);
    if (text == null || !isMasterPlaylist(text)) return null;
    final variants = parseM3u8Variants(text);
    if (variants.length < 2) return null;

    // 变体里的 URI 可能是相对路径，相对 m3u8 自身位置解析。
    final base = url.substring(0, url.lastIndexOf('/') + 1);
    String absUri(String uri) {
      if (uri.startsWith('http://') ||
          uri.startsWith('https://') ||
          uri.startsWith('/')) {
        return uri;
      }
      return '$base$uri';
    }

    final qualities = <MediaQuality>[];
    for (var i = 0; i < variants.length; i++) {
      final v = variants[i];
      qualities.add(
        MediaQuality(
          id: 'm3u8_$i',
          quality: v.qualityLabel,
          widthPx: v.width,
          heightPx: v.height,
          bitrateKbps: v.bandwidthBps ~/ 1000,
          audioTrack: 'original',
          isDefault: i == 0,
          url: absUri(v.uri),
        ),
      );
    }

    return PlaybackOptions(
      lines: <MediaLine>[MediaLine(no: 1, name: '线路 1', qualities: qualities)],
      audioTracks: const <AudioTrackOption>[],
      defaultMediaId: null,
      hasVariants: true,
    );
  }

  /// 读取 m3u8 文本：本地文件直接读，http(s) 用 HttpClient 拉。
  Future<String?> _readM3u8Text(String url) async {
    try {
      if (url.startsWith('http://') || url.startsWith('https://')) {
        final client = HttpClient();
        try {
          final req = await client.getUrl(Uri.parse(url));
          final res = await req.close().timeout(const Duration(seconds: 10));
          if (res.statusCode >= 400) return null;
          return await res.transform<String>(utf8.decoder).join();
        } finally {
          client.close(force: true);
        }
      }
      var path = url;
      if (path.startsWith('file://')) {
        path = Uri.parse(path).toFilePath();
      }
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// 切换音轨 / 清晰度 / 线路。
  /// 真实切换：找到匹配的媒体版本 → 保持进度 → 重建播放器。
  Future<void> _selectMedia({
    String? track,
    String? quality,
    int? lineNo,
  }) async {
    setState(() {
      if (track != null) _selectedTrack = track;
      if (quality != null) _selectedQuality = quality;
      if (lineNo != null) _selectedLineNo = lineNo;
    });

    final target = _resolveMedia();
    if (target == null) {
      showAppSnack(context, '没有找到匹配的版本');
      return;
    }

    final parts = <String>[];
    if (track != null) parts.add(_trackLabel(track));
    if (quality != null) parts.add(target.qualityLabel);
    if (lineNo != null)
      parts.add(target.lineName.isEmpty ? '线路 $lineNo' : target.lineName);

    final resumeAt = _positionSec;
    await _switchMedia(target, resumeAt, parts.join(' · '));
  }

  /// 按当前选择（音轨/清晰度/线路）从媒体版本里挑一条。
  MediaVariant? _resolveMedia() {
    final all = <MediaVariant>[];
    for (final line in _mediaOptions.lines) {
      if (line.no != _selectedLineNo) continue;
      for (final q in line.qualities) {
        all.add(
          MediaVariant(
            id: q.id,
            episodeId: _episodeId,
            lineNo: line.no,
            lineName: line.name,
            quality: q.quality,
            widthPx: q.widthPx,
            heightPx: q.heightPx,
            bitrateKbps: q.bitrateKbps,
            audioTrack: q.audioTrack,
            audioTrackName: '',
            isDefault: q.isDefault,
            // m3u8 码率变体自带地址；episode_media 版本没有（为 null）。
            mediaUrl: q.url,
          ),
        );
      }
    }
    if (all.isEmpty) return null;
    var candidates = all;
    if (_selectedTrack.isNotEmpty) {
      final byTrack = all.where((m) => m.audioTrack == _selectedTrack).toList();
      if (byTrack.isNotEmpty) candidates = byTrack;
    }
    if (_selectedQuality.isNotEmpty) {
      final byQuality = candidates
          .where((m) => m.quality == _selectedQuality)
          .toList();
      if (byQuality.isNotEmpty) candidates = byQuality;
    }
    return candidates.first;
  }

  /// 切换媒体：拿新地址 → 保持进度 → 重建 controller。
  Future<void> _switchMedia(
    MediaVariant target,
    int resumeAt,
    String label,
  ) async {
    String? absolute;
    if (target.mediaUrl != null && target.mediaUrl!.isNotEmpty) {
      absolute = _absoluteMediaUrl(target.mediaUrl!);
    } else if (target.mediaPath != null && target.mediaPath!.isNotEmpty) {
      absolute = _absoluteMediaUrl(target.mediaPath!);
    }
    if (absolute == null) {
      showAppSnack(context, '这个版本没有可播放的地址', error: true);
      return;
    }
    if (absolute == _mediaUrl) {
      showAppSnack(context, '已经是 $label');
      return;
    }

    final wasPlaying = _playing;
    setState(() => _initializing = true);
    try {
      _ticker?.cancel();
      await _disposeController();

      _mediaUrl = absolute;
      await _initPlayer(resumeAt, autoPlay: wasPlaying);
      if (!mounted) return;
      showAppSnack(context, '已切换到 $label');
    } catch (e) {
      if (!mounted) return;
      setState(() => _initializing = false);
      showAppSnack(context, '切换失败：${friendlyError(e)}', error: true);
    }
  }

  String _trackLabel(String code) {
    switch (code) {
      case 'zh':
        return '中文';
      case 'en':
        return 'English';
      case 'original':
        return '原声';
      default:
        return code;
    }
  }

  SubtitleTrack? _pickSubtitleTrack() {
    if (_subtitleTracks.isEmpty) return null;
    if (_subtitleLang.isNotEmpty) {
      for (final track in _subtitleTracks) {
        if (track.lang == _subtitleLang) return track;
      }
    }
    return _subtitleTracks.firstWhere(
      (track) => track.isDefault,
      orElse: () => _subtitleTracks.first,
    );
  }

  /// 单机模式的媒体地址就是它本身：
  ///   * 网络地址（`http(s)://`）原样返回
  ///   * 本地文件路径（`file://` / 绝对路径 / `media/a.mp4` 这类相对路径）也原样返回
  /// 单机没有服务器，没有再拼 `baseUrl` 的必要。
  String _absoluteMediaUrl(String url) => url;

  double _speedValue(dynamic value) {
    final parsed = double.tryParse('${value ?? ''}');
    if (parsed == null) return 1.0;
    return parsed.clamp(0.75, 1.5).toDouble();
  }

  int _repeatValue(dynamic value) {
    switch ('${value ?? ''}') {
      case 'all':
      case '1':
        return 1;
      case 'one':
      case '2':
        return 2;
      default:
        return 0;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _autoNextTimer?.cancel();
    _hideControlsTimer?.cancel();
    _seekHintTimer?.cancel();
    unawaited(_disposeController());
    // 阶段 C1：离开页面必须停掉后台音频，否则会一直响。
    unawaited(_audioHandler?.stop());
    _audioHandler = null;
    // 恢复屏幕方向与系统栏，否则会卡在横屏/沉浸。
    _exitImmersive();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.dark);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 阶段 C1：走后台音频通道时，切后台/锁屏不能暂停 ——
    // 这正是引入 audio_service 的目的。视频仍照旧暂停（后台放视频没有意义，也费流量）。
    if (_audioHandler != null) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pause();
    }
  }

  Future<void> _authorize() async {
    setState(() {
      _authorizing = true;
      _error = null;
      _authErrorData = null;
      _locked = false;
      _lockReason = null;
      _completionShown = false;
      _pendingSec = 0;
      _seq = 0;
      _tickCount = 0;
      unawaited(_disposeController());
      _sessionId = null;
      _subtitleTracks = const [];
      _cues = const [];
      _activeSubtitle = null;
      _introEndSec = 0;
      _outroStartSec = 0;
      _outroHandled = false;
      _autoNextTimer?.cancel();
      _autoNextRemaining = 0;
    });
    try {
      // 单机：本地跑完「播放前检查 → 开会话」，抛的拒绝异常结构与
      // ApiException 对齐（code / message / data），下面的 catch 分支通用。
      final data = await (await LocalApp.instance()).authorizePlay(
        widget.profileId,
        _episodeId,
        taskId: _taskId,
      );
      if (!mounted) return;
      _sessionId = data['sessionId'] as String?;
      _mediaUrl = _absoluteMediaUrl(data['mediaUrl']?.toString() ?? '');

      // 阶段 2.1（C2）：优先读本地已下载的文件 —— 断网也能播。
      // 注意：仍然要先 authorize 拿到 sessionId，因为观看时长需要计数，
      // 这是家庭版的时长管控基础，不能因为离线就绕过。
      try {
        final localPath = await DownloadService.localPathFor(_episodeId);
        if (localPath != null && localPath.isNotEmpty) {
          _playingLocalFile = true;
          _localFilePath = localPath;
        }
      } catch (_) {
        /* 查不到就当没下载 */
      }
      _mediaType = data['mediaType']?.toString() ?? _mediaType;
      _quota = data['quota'] is Map
          ? Quota.fromJson(Map<String, dynamic>.from(data['quota'] as Map))
          : _quota;
      final episode = data['episode'] is Map
          ? Map<String, dynamic>.from(data['episode'] as Map)
          : <String, dynamic>{};
      final parsedEpisode = Episode.fromJson(episode);
      _title = parsedEpisode.title.isNotEmpty ? parsedEpisode.title : _title;
      _coverUrl = parsedEpisode.coverUrl;
      _contentId = parsedEpisode.contentId;
      _durationSec = parsedEpisode.durationSec;
      _subtitleTracks = parsedEpisode.subtitles;
      _introEndSec = parsedEpisode.introEndSec;
      _outroStartSec = parsedEpisode.outroStartSec;
      // 阶段 1.6：点读词表（后端授权响应直接带 episode.pointWords）
      _pointWords = (episode['pointWords'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _dismissedPointWords.clear();
      _activeSubtitle = _pickSubtitleTrack();
      // P2：根据已有轨道推断初始档位
      _subtitleMode = _inferSubtitleMode();
      final resume = asInt(data['resumePositionSec']);
      _lastKnownPosition = resume;
      _downloaded = _playingLocalFile;
      setState(() => _authorizing = false);
      unawaited(_loadFavoriteState());
      if (_contentId.isNotEmpty) _loadQueue();
      if (_subtitlesOn && _activeSubtitle != null) {
        unawaited(_loadSubtitle(_activeSubtitle!));
      }
      unawaited(_loadMediaOptions());
      // 阶段 2.5：视频播完后推荐配套音频
      if (!_isAudio) unawaited(_loadRelatedAudio());
      await _initPlayer(resume);
    } on LocalPlayException catch (e) {
      _handleAuthorizeRejection(e.code, e.message, e.data);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _authorizing = false;
        _error = friendlyError(e);
      });
    }
  }

  /// 播放被拒（禁播时段 / 额度用完 / 先完成计划）时统一落到这里。
  ///
  /// 两种模式共用：联网抛 `ApiException`，单机抛 `LocalPlayException`，
  /// 两者的 `code / message / data` 语义一致。
  void _handleAuthorizeRejection(
    String code,
    String message,
    Map<String, dynamic>? data,
  ) {
    if (!mounted) return;
    setState(() {
      _authorizing = false;
      _error = message;
      _authErrorData = data;
      _locked =
          code == 'QUOTA_EXHAUSTED' ||
          code == 'QUIET_HOURS' ||
          code == 'SESSION_LIMIT';
      _lockReason = code;
      if (data?['quota'] is Map) {
        _quota = Quota.fromJson(
          Map<String, dynamic>.from(data!['quota'] as Map),
        );
      }
    });
  }

  Future<void> _loadQueue() async {
    final preset = widget.queue;
    if (preset != null && preset.isNotEmpty) {
      final index = preset.indexWhere((e) => e.id == _episodeId);
      setState(() {
        _queue = preset;
        _queueIndex = index;
      });
      return;
    }
    try {
      final detail = await (await LocalApp.instance()).contentDetail(
        _contentId,
        profileId: widget.profileId,
      );
      if (detail == null || !mounted) return;
      final content = ContentItem.fromJson(Map<String, dynamic>.from(detail));
      final active = content.episodes
          .where((e) => e.status == 'active' && e.mediaAvailable)
          .toList();
      final index = active.indexWhere((e) => e.id == _episodeId);
      setState(() {
        _queue = active;
        _queueIndex = index;
      });
    } catch (_) {}
  }

  /// 加载全部字幕轨并合并成一份 cue 列表。
  ///
  /// 不再区分“主轨/副轨”：无论资源是「分离轨」还是「单文件双语」，「中文 /
  /// 英文 / 双语」都从同一份合并 cues 里按行取，[SubtitleCue.textFor] 负责过滤。
  Future<void> _loadSubtitle(SubtitleTrack track) async {
    try {
      final merged = <SubtitleCue>[];
      for (final t in _subtitleTracks) {
        final raw = await _readSubtitleText(t);
        if (raw.trim().isEmpty) continue;
        merged.addAll(parseSubtitleCues(raw));
      }
      merged.sort((a, b) => a.start.compareTo(b.start));
      var hasZh = false;
      var hasEn = false;
      for (final c in merged) {
        if (c.hasChinese) hasZh = true;
        if (c.hasEnglish) hasEn = true;
      }
      if (!mounted) return;
      setState(() {
        _activeSubtitle = track;
        _cues = merged;
        _allCuesLoaded = true;
        _hasChineseLines = hasZh;
        _hasEnglishLines = hasEn;
        // 首次加载后按实际语言行重算档位（之前可能是根据轨道猜的）
        if (_subtitlesOn) {
          var mode = _inferSubtitleMode();
          if (mode == SubtitleMode.off && merged.isNotEmpty) {
            // 拆不出语言（全是符号等）→ 用双语档走原文兜底
            mode = SubtitleMode.bilingual;
          }
          _subtitleMode = mode;
        }
        _subtitlesOn = merged.isNotEmpty && _subtitleMode != SubtitleMode.off;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _cues = const [];
        _allCuesLoaded = true;
        _hasChineseLines = false;
        _hasEnglishLines = false;
        _subtitlesOn = false;
      });
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  void _completeReady() {
    final completer = _readyCompleter;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  /// 轮询底层控制器是否已就绪，作为事件回调的兜底。
  ///
  /// 上限约 20 秒，与 [_initPlayer] 的 timeout 对齐；就绪或报错即返回。
  Future<void> _pollUntilReady(BetterPlayerController controller) async {
    for (var i = 0; i < 170; i++) {
      if (!mounted) return;
      if (controller.isReady || controller.hasErrorNow) return;
      await Future.delayed(const Duration(milliseconds: 120));
    }
  }

  /// 释放当前 better_player：先摘事件监听，再释放底层数据源。
  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    if (_eventListener != null) {
      controller.removeEventsListener(_eventListener!);
    }
    _eventListener = null;
    _completeReady();
    _readyCompleter = null;
    // 初始化失败/已释放时 pause 可能抛错，释放流程本身不能再抛。
    try {
      await controller.pause();
    } catch (_) {}
    try {
      controller.dispose(forceDispose: true);
    } catch (_) {}
    _playerPositionMs = 0;
    _playerDurationMs = 0;
    _playerPlaying = false;
    _playerBuffering = false;
    _playerError = null;
  }

  /// better_player 的事件入口：播放/缓冲/进度/完播/异常统一在这里落地。
  void _onBetterPlayerEvent(
    BetterPlayerEvent event,
    BetterPlayerController controller,
  ) {
    if (!mounted) return;
    switch (event.betterPlayerEventType) {
      case BetterPlayerEventType.initialized:
        _playerDurationMs = controller.totalDuration.inMilliseconds;
        _playerPlaying = controller.isPlayingNow;
        _playerError = null;
        _completeReady();
        setState(() {});
        break;
      case BetterPlayerEventType.progress:
        final progress = event.parameters?['progress'];
        final duration = event.parameters?['duration'];
        if (progress is Duration) {
          _playerPositionMs = progress.inMilliseconds;
          _lastKnownPosition = progress.inSeconds;
        }
        if (duration is Duration) _playerDurationMs = duration.inMilliseconds;
        setState(() {});
        break;
      case BetterPlayerEventType.play:
        _playerPlaying = true;
        _scheduleHideControls();
        setState(() {});
        break;
      case BetterPlayerEventType.pause:
        _playerPlaying = false;
        setState(() {});
        break;
      case BetterPlayerEventType.bufferingStart:
        _playerBuffering = true;
        setState(() {});
        break;
      case BetterPlayerEventType.bufferingEnd:
        _playerBuffering = false;
        setState(() {});
        break;
      case BetterPlayerEventType.seekTo:
        _playerPositionMs = controller.currentPosition.inMilliseconds;
        _lastKnownPosition = controller.currentPosition.inSeconds;
        setState(() {});
        break;
      case BetterPlayerEventType.finished:
        _onPlaybackEnded();
        break;
      case BetterPlayerEventType.exception:
        _playerError = event.parameters?['exception']?.toString();
        _completeReady();
        setState(() {});
        break;
      default:
        break;
    }
  }

  Future<void> _initPlayer(int resumeSec, {bool autoPlay = true}) async {
    if (_mediaUrl == null || _mediaUrl!.isEmpty) {
      setState(() => _error = '这个节目还没有可播放的媒体文件');
      return;
    }
    setState(() => _initializing = true);

    // 阶段 C1：音频（或只听模式）走后台服务，
    // 否则关屏幕/切后台系统会回收播放器，声音就断了。
    if (_shouldUseBackgroundAudio) {
      await _initBackgroundAudio(resumeSec);
      return;
    }

    // 阶段 2.1：优先本地文件（离线可播）
    final localPath = _playingLocalFile ? _localFilePath : null;
    final useLocalFile = localPath != null && localPath.isNotEmpty;
    final url = useLocalFile ? localPath : _mediaUrl!;

    final ready = Completer<void>();
    _readyCompleter = ready;
    // 注意：better_player 在构造函数里同步派发 setupDataSource 事件，
    // 那一刻 _controller 还没赋值。这里必须用可空读取，
    // 否则闭包捕获未初始化的 late 变量会直接抛 LateInitializationError，
    // 把整个数据源初始化中断掉（表现为永远加载失败）。
    void onEvent(BetterPlayerEvent event) {
      final current = _controller;
      if (current == null) return;
      _onBetterPlayerEvent(event, current);
    }

    final controller = createBetterPlayerController(
      url,
      isFile: useLocalFile,
      autoPlay: false,
      onEvent: onEvent,
    );
    _eventListener = onEvent;
    _controller = controller;

    try {
      // better_player 的构造是异步初始化的：等 initialized / exception 事件，
      // 之后再做 seek、倍速和播放，避免对未就绪的底层控制器下指令。
      // 同时轮询底层状态兜底：万一事件因时序问题漏接，也不会永远卡在加载中。
      await Future.any<void>([
        ready.future,
        _pollUntilReady(controller),
      ]).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (_playerError != null || controller.hasErrorNow) {
        throw StateError(
          _playerError ?? controller.errorDescription ?? '媒体加载失败',
        );
      }
      // 事件可能没带上时长，这里再对齐一次。
      if (_playerDurationMs <= 0) {
        _playerDurationMs = controller.totalDuration.inMilliseconds;
      }

      await controller.setSpeed(_speed);
      final durationSec = controller.totalDuration.inSeconds;
      if (resumeSec > 3 && durationSec > resumeSec + 4) {
        await controller.seekTo(Duration(seconds: resumeSec));
      }
      if (_skipIntro && _introEndSec > 3 && _introEndSec < durationSec - 5) {
        final current = controller.currentPosition.inSeconds;
        if (current < _introEndSec) {
          await controller.seekTo(Duration(seconds: _introEndSec));
        }
      }
      setState(() => _initializing = false);
      _startTicker();
      if (autoPlay) {
        try {
          await controller.play();
          _needsGesture = false;
        } catch (_) {
          if (mounted) setState(() => _needsGesture = true);
        }
      }
    } catch (e) {
      await _disposeController();
      if (!mounted) return;
      debugPrint('[player] 媒体加载失败: $e');
      setState(() {
        _initializing = false;
        _error = '视频加载失败，请检查资源文件或换个网络再试';
      });
    } finally {
      if (identical(_readyCompleter, ready)) _readyCompleter = null;
    }
  }

  /// 是否走后台音频通道（C1）。
  ///
  /// 音频内容与「只听模式」都需要关屏幕不断音，
  /// 但只在原生平台且有可用 handler 时启用；
  /// Web/桌面/handler 初始化失败时退回 video_player。
  bool get _shouldUseBackgroundAudio =>
      (_isAudio || _audioOnly) && AudioHandlerHolder.handler != null;

  /// 用后台服务载入并播放。时间/播放状态由 handler 提供，
  /// 心跳上报仍由本页的 ticker 负责，不改变计费逻辑。
  Future<void> _initBackgroundAudio(int resumeSec) async {
    final handler = AudioHandlerHolder.handler;
    if (handler == null) {
      setState(() {
        _initializing = false;
        _error = '后台音频不可用';
      });
      return;
    }
    try {
      // 先把旧视频控制器拆掉，避开两路声音同时响
      await _disposeController();

      final durationSec = _durationSec;
      var startAt = resumeSec > 3 && durationSec > resumeSec + 4
          ? resumeSec
          : 0;
      if (_skipIntro &&
          _introEndSec > 3 &&
          _introEndSec < durationSec - 5 &&
          startAt < _introEndSec) {
        startAt = _introEndSec;
      }

      await handler.load(
        // 阶段 2.1：本地文件优先
        (_playingLocalFile && (_localFilePath ?? '').isNotEmpty)
            ? _localFilePath!
            : _mediaUrl!,
        title: _title,
        coverUrl: _coverUrl,
        initialPosition: Duration(seconds: startAt),
        autoPlay: true,
      );
      await handler.setSpeed(_speed);

      if (!mounted) return;
      setState(() {
        _audioHandler = handler;
        _initializing = false;
        _needsGesture = false;
        _lastKnownPosition = startAt;
      });
      _startTicker();
    } catch (e) {
      if (!mounted) return;
      debugPrint('[player] 音频加载失败: $e');
      setState(() {
        _initializing = false;
        _error = '音频加载失败，请稍后重试';
      });
    }
  }

  /// 阶段 1.7：打开剧情配音。
  ///
  /// 带上当前播放位置作为默认起点 —— 孩子通常是「听到这儿想试试」
  /// 才点进来的，默认从当前位置开始最自然。
  Future<void> _openDubbing() async {
    final url = _mediaUrl;
    if (url == null || url.isEmpty) {
      showAppSnack(context, '媒体还没准备好', error: true);
      return;
    }
    final wasPlaying = _playing;
    await _pause();
    if (!mounted) return;
    final startAt = _positionSec;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DubbingScreen(
          episodeId: _episodeId,
          episodeTitle: _title,
          mediaUrl: url,
          durationSec: _durationSecSafe,
          startSec: startAt,
          endSec: (startAt + 12).clamp(
            0,
            _durationSecSafe > 0 ? _durationSecSafe : 9999,
          ),
        ),
      ),
    );
    if (mounted && wasPlaying) {
      await _playPause();
    }
  }

  /// 阶段 2.5：找一段与本集同系列的音频（看完动画后推荐）。
  ///
  /// 原版的学习理念是「先看后听」：同一套内容换模态再输入一遍，
  /// 孩子对剧情已经有预期，听力理解就容易得多。
  Future<void> _loadRelatedAudio() async {
    if (!_isAudio) return;
    final state = AppScope.read(context);
    final local = await localApp(context);
    if (!mounted) return;
    final profile = state.activeProfile;
    if (profile == null) return;

    // P2：优先调个性化推荐接口（完播率 + 遗忘曲线 + 级别接近度）。
    // 拿不到时退回原来的「按级别取第一条」，保证有东西可推荐。
    try {
      final data = await local.recommendAudio(
        profile.id,
        limit: 5,
        excludeContentId: _contentId,
      );
      final recs = (data['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      if (recs.isNotEmpty) {
        final top = recs.first;
        final contentId = asString(top['id']);
        // 推荐只给了内容，还需要拿到它的 episodes 才能播放
        final all = await local.contentList(
          profileId: profile.id,
          type: 'audio',
          limit: 40,
        );
        if (!mounted) return;
        final items = (all['items'] as List? ?? [])
            .map(
              (e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        final match = items.where((c) => c.id == contentId).toList();
        if (match.isNotEmpty) {
          setState(() {
            _relatedAudio = match.first;
            _relatedReason = asString(top['reason']);
          });
          return;
        }
      }
    } catch (_) {
      // 推荐接口失败就走回头路
    }

    try {
      final data = await local.contentList(
        profileId: profile.id,
        type: 'audio',
        limit: 8,
      );
      if (!mounted) return;
      final items = (data['items'] as List? ?? [])
          .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((c) => c.id != _contentId)
          .toList();
      if (items.isEmpty) return;
      // 优先同级别
      items.sort((a, b) {
        final aSame = a.levelId == profile.currentLevelId ? 0 : 1;
        final bSame = b.levelId == profile.currentLevelId ? 0 : 1;
        return aSame.compareTo(bSame);
      });
      setState(() {
        _relatedAudio = items.first;
        _relatedReason = '';
      });
    } catch (_) {
      /* 推荐失败不打扰 */
    }
  }

  /// 跳到推荐的音频：结束当前会话，开一个新的播放器。
  Future<void> _openRelatedAudio() async {
    final target = _relatedAudio;
    if (target == null) return;
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    final ep = target.episodes.isNotEmpty ? target.episodes.first : null;
    if (profile == null || ep == null) {
      showAppSnack(context, '这段音频还没有可播放的节目', error: true);
      return;
    }
    await _endCurrentSession();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          profileId: profile.id,
          episodeId: ep.id,
          mediaType: 'audio',
          titleHint: target.title,
        ),
      ),
    );
  }

  /// 播一个单词的素材音频（家长上传过 audio_url 时用）。
  /// 成功播放返回 true；失败返回 false，调用方降级到 TTS。
  Future<bool> _playWordAudio(String url) async {
    final absolute = _absoluteMediaUrl(url);
    if (absolute.isEmpty) return false;
    final player = AudioPlayer();
    try {
      await player.setUrl(absolute);
      await player.setVolume(1);
      // 短音频播完即释放，避免多个点读词叠在一起。
      player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          unawaited(player.dispose());
        }
      });
      await player.play();
      return true;
    } catch (_) {
      await player.dispose();
      return false;
    }
  }

  /// 阶段 1.6：根据当前播放位置，决定要不要弹点读词。
  void _syncPointWord() {
    if (_pointWords.isEmpty) return;
    final pos = _positionSec;
    // 已经有一个在显示，且仍在窗口内 → 保持不动
    final current = _activePointWord;
    if (current != null &&
        shouldShowPointWord(current, pos, _dismissedPointWords)) {
      return;
    }
    // 否则找一个新的
    Map<String, dynamic>? next;
    for (final w in _pointWords) {
      if (shouldShowPointWord(w, pos, _dismissedPointWords)) {
        next = w;
        break;
      }
    }
    if (next != current) {
      setState(() => _activePointWord = next);
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    if (!mounted || _locked || _completionShown || _exiting) return;
    // 两条通道二选一：后台音频时没有视频控制器
    final controller = _controller;
    final handler = _audioHandler;
    if (controller == null && handler == null) return;
    if (_playerError != null) return;
    if (_sleepRemainingSec > 0) {
      _sleepRemainingSec -= 1;
      if (_sleepRemainingSec <= 0) {
        _sleepRemainingSec = 0;
        unawaited(_pause());
        if (mounted) showAppSnack(context, '定时关闭时间到，已经暂停播放');
        setState(() {});
        return;
      }
      setState(() {});
    }
    // 只有真的在播才计时，避免暂停时白扣额度
    if (handler != null) {
      if (handler.playing) _pendingSec += 1;
    } else {
      if (_playerPlaying && !_playerBuffering && !controller!.hasErrorNow) {
        _pendingSec += 1;
      }
      // 片尾跳过：原来挂在 controller listener 上，现在由事件 + ticker 兜底。
      if (!_completionShown &&
          !_locked &&
          _skipOutro &&
          !_outroHandled &&
          _outroStartSec > 0 &&
          _durationSecSafe > _outroStartSec + 2 &&
          _positionSec >= _outroStartSec) {
        _outroHandled = true;
        unawaited(_onPlaybackEnded());
        return;
      }
    }
    _tickCount += 1;
    if (_tickCount % 15 == 0) {
      _beat();
    }
    // 阶段 1.6：检查是否有该弹出来的点读词
    _syncPointWord();
    // 后台音频没有 controller listener 帮忙刷新，
    // 由 ticker 每秒重建一次，否则进度条与时间不动。
    if (handler != null && mounted) {
      setState(() {
        _lastKnownPosition = _positionSec;
      });
    }
  }

  Future<void> _beat({String? state, bool force = false}) async {
    if (!mounted || _sessionId == null || _beating || _exiting) return;
    final pending = _pendingSec;
    if (!force && pending <= 0 && state != 'paused') {
      // Still send an occasional zero heartbeat to learn about quiet hours / locks.
      if (_tickCount % 60 != 0) return;
    }
    _beating = true;
    final sendSec = math.min(pending, 20);
    final seq = _seq + 1;
    final position = _positionSec;
    await _beatLocally(sendSec: sendSec, seq: seq, position: position);
  }

  /// 单机版心跳：本地累计时长 / 推进任务 / 重算配额。
  ///
  /// 本地不拉网络，所以不会出现「网络有点慢」的提示；这里也顺手把
  /// 本地自动解锁的徽章交给同一个弹窗队列（与联网行为一致）。
  Future<void> _beatLocally({
    required int sendSec,
    required int seq,
    required int position,
  }) async {
    try {
      final data = await LocalApp.instance();
      // 心跳：本地只认位置增量，sendSec 仅用于对齐联网日志语义。
      await data.plans.heartbeat(_sessionId!, positionSec: position, seq: seq);
      _seq = seq;
      _pendingSec = math.max(0, _pendingSec - sendSec);
      if (!mounted) return;

      // 任务是否被心跳自动标成完成（看完 80% 就完成）。
      final beforeTask = _taskId;
      final taskDone = await _localTaskCompleted(beforeTask);
      if (taskDone) _showTaskBadge();

      // 重算配额 + 锁状态（额度用完 / 单次上限到）。
      final quota = await data.plans.homeQuota(widget.profileId);
      final mediaQuota = quota[_mediaType == 'audio' ? 'audio' : 'video'];
      if (!mounted) return;
      setState(() {
        if (mediaQuota is Map) {
          _quota = Quota.fromJson(Map<String, dynamic>.from(mediaQuota));
        }
        _syncWarning = null;
        final remaining = _quota?.remainingSec ?? -1;
        final unlimited = _quota?.unlimited ?? false;
        if (!unlimited && remaining == 0) {
          _locked = true;
          _lockReason = 'QUOTA_EXHAUSTED';
        }
      });
      if (_locked) _onLocked();

      // 本地自动徽章：心跳推进任务后重新检查一遍，新解锁的排队弹窗。
      await _checkLocalBadges();
    } catch (_) {
      if (!mounted) return;
      setState(() => _syncWarning = '记录进度时出了点问题，下次会自动补上');
    } finally {
      _beating = false;
    }
  }

  /// 本地：某个任务是否已经完成。
  Future<bool> _localTaskCompleted(String? taskId) async {
    if (taskId == null || taskId.isEmpty) return false;
    final local = await LocalApp.instance();
    final rows = await local.db.query(
      'daily_tasks',
      columns: <String>['status'],
      where: 'id = ?',
      whereArgs: <Object?>[taskId],
      limit: 1,
    );
    return rows.isNotEmpty && (rows.first['status'] as String?) == 'completed';
  }

  /// 本地：跑一遍自动徽章，把新解锁的交给弹窗队列。
  Future<void> _checkLocalBadges() async {
    if (_profileIdForBadges.isEmpty) return;
    final local = await LocalApp.instance();
    final doneRows = await local.db.rawQuery(
      '''
      SELECT COUNT(1) AS n FROM daily_tasks t
      JOIN daily_plans p ON p.id = t.plan_id
      WHERE p.profile_id = ? AND t.status = 'completed'
      ''',
      <Object?>[_profileIdForBadges],
    );
    final done = (doneRows.first['n'] as int?) ?? 0;
    final stats = await local.wordStats(_profileIdForBadges, 999);
    final codes = await local.growth.checkAutoBadges(
      _profileIdForBadges,
      totalTasksDone: done,
      masteredWords: toInt(stats['mastered']),
    );
    if (codes.isEmpty) return;
    final all = await local.growth.badges(_profileIdForBadges);
    final badges = all
        .where((b) => codes.contains('${b["code"]}'))
        .map((b) => GrowthBadge.fromJson(Map<String, dynamic>.from(b)))
        .toList();
    if (badges.isEmpty) return;
    _maybeShowNewBadges(
      badges
          .map(
            (b) => <String, dynamic>{
              'id': b.id,
              'code': b.code,
              'title': b.title,
              'description': b.description,
              'icon': b.icon,
              'earned': true,
            },
          )
          .toList(),
    );
  }

  void _showTaskBadge() {
    if (!mounted) return;
    setState(() => _taskBadge = true);
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) setState(() => _taskBadge = false);
    });
  }

  /// 当前孩子的 id（播放心跳的自动徽章检查用）。
  String get _profileIdForBadges => widget.profileId;

  /// 弹新解锁的徽章（修复：徽章弹窗时机）。
  ///
  /// 后端在任务完成时返回 `newBadges`，这里排队逐个弹。
  /// 播放中弹窗会遮挡画面，所以先暂停，关掉后恢复。
  void _maybeShowNewBadges(dynamic raw) {
    if (raw is! List || raw.isEmpty) return;
    if (_badgesShowing) return;
    final badges = raw
        .map((e) => GrowthBadge.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    unawaited(_queueBadgeDialogs(badges));
  }

  Future<void> _queueBadgeDialogs(List<GrowthBadge> badges) async {
    _badgesShowing = true;
    final wasPlaying = _playing;
    try {
      if (wasPlaying) await _pause();
      for (var i = 0; i < badges.length; i++) {
        if (!mounted) return;
        await showAppDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => BadgeUnlockDialog(
            badge: badges[i],
            remaining: badges.length - i - 1,
          ),
        );
      }
    } finally {
      _badgesShowing = false;
      // 弹完继续播，不让弹窗打断学习节奏
      if (mounted && wasPlaying && !_locked && !_completionShown) {
        await _playPause();
      }
    }
  }

  Future<void> _onPlaybackEnded() async {
    if (_completionShown || !mounted) return;
    setState(() => _completionShown = true);
    await _controller?.pause();
    await _beat(force: true, state: 'paused');
    if (!mounted) return;
    if (_repeatMode == 2) {
      await _replay();
      return;
    }
    if (_autoplayNext && _canAdvance) {
      _startAutoNext();
      return;
    }
    setState(() {});
  }

  void _startAutoNext() {
    _autoNextTimer?.cancel();
    setState(() => _autoNextRemaining = 3);
    _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_autoNextRemaining <= 1) {
        timer.cancel();
        setState(() => _autoNextRemaining = 0);
        unawaited(_playNextEpisode());
      } else {
        setState(() => _autoNextRemaining -= 1);
      }
    });
  }

  void _onLocked() {
    _pauseBoth();
    if (_syncWarning != null) return;
    if (mounted) setState(() {});
  }

  /// 两条通道都要停：锁定时不能让后台音频继续响。
  void _pauseBoth() {
    _controller?.pause();
    unawaited(_audioHandler?.pause());
  }

  Future<void> _pause() async {
    // 暂停时控制条常驻，不自动淡出。
    _hideControlsTimer?.cancel();
    final handler = _audioHandler;
    if (handler != null) {
      if (handler.playing) {
        await handler.pause();
        await _beat(force: true, state: 'paused');
      }
      if (mounted) setState(() => _controlsVisible = true);
      return;
    }
    final controller = _controller;
    if (controller == null) return;
    if (controller.isPlayingNow) {
      await controller.pause();
      await _beat(force: true, state: 'paused');
    }
    if (mounted) setState(() => _controlsVisible = true);
  }

  Future<void> _playPause() async {
    if (_locked || _completionShown) return;

    // 后台音频通道
    final handler = _audioHandler;
    if (handler != null) {
      try {
        if (handler.playing) {
          await _pause();
        } else {
          await handler.play();
          if (mounted) {
            setState(() {});
            _scheduleHideControls();
          }
        }
      } catch (e) {
        if (mounted) showAppSnack(context, '播放失败：$e', error: true);
      }
      return;
    }

    final controller = _controller;
    if (controller == null) return;
    if (_needsGesture) {
      try {
        await controller.play();
        if (mounted) setState(() => _needsGesture = false);
        return;
      } catch (e) {
        if (mounted) showAppSnack(context, '请再点一次播放：$e', error: true);
        return;
      }
    }
    if (controller.isPlayingNow) {
      await _pause();
    } else {
      await controller.play();
      if (mounted) {
        setState(() {});
        _scheduleHideControls();
      }
    }
  }

  Future<void> _seekRelative(int seconds, {bool keepControls = true}) async {
    // 后台音频：handler 自己管 position/duration
    final handler = _audioHandler;
    if (handler != null) {
      final target = handler.position + Duration(seconds: seconds);
      final duration = handler.duration ?? Duration.zero;
      final clamped = Duration(
        milliseconds: target.inMilliseconds.clamp(
          0,
          math.max(0, duration.inMilliseconds),
        ),
      );
      await handler.seek(clamped);
      _lastKnownPosition = clamped.inSeconds;
      if (mounted) {
        setState(() {});
        if (keepControls) _showControls();
      }
      return;
    }

    final controller = _controller;
    if (controller == null) return;
    final target = controller.currentPosition + Duration(seconds: seconds);
    final duration = controller.totalDuration;
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(
        0,
        math.max(0, duration.inMilliseconds),
      ),
    );
    await controller.seekTo(clamped);
    _playerPositionMs = clamped.inMilliseconds;
    _lastKnownPosition = clamped.inSeconds;
    if (mounted) {
      setState(() {});
      if (keepControls) _showControls();
    }
  }

  Future<void> _setSpeed(double speed) async {
    setState(() {
      _speed = speed;
    });
    await _controller?.setSpeed(speed);
    await _audioHandler?.setSpeed(speed);
  }

  Future<void> _unlockByParent() async {
    final allowed = await ensureParentAccess(context, force: true);
    if (!allowed || !mounted) return;
    try {
      // 单机：本地把已用时长减回去（等价于补额度）。
      final data = await (await LocalApp.instance()).unlockSession(
        profileId: widget.profileId,
        mediaType: _mediaType,
        minutes: 15,
      );
      if (!mounted) return;
      setState(() {
        if (data['quota'] is Map) {
          _quota = Quota.fromJson(
            Map<String, dynamic>.from(data['quota'] as Map),
          );
        }
        _locked = false;
        _lockReason = null;
        _authErrorData = null;
        _error = null;
      });
      if (_sessionId != null && _controller != null) {
        await _controller!.play();
        _startTicker();
      } else {
        await _authorize();
      }
    } catch (e) {
      if (mounted) showAppSnack(context, '解锁失败：$e', error: true);
    }
  }

  int? _nextIndex({required bool wrap}) {
    if (_queue.length <= 1 || _queueIndex < 0) return null;
    if (_shuffle) {
      final candidates = [
        for (var i = 0; i < _queue.length; i++)
          if (i != _queueIndex) i,
      ];
      return candidates[_random.nextInt(candidates.length)];
    }
    final next = _queueIndex + 1;
    if (next < _queue.length) return next;
    return wrap ? 0 : null;
  }

  int? _previousIndex({required bool wrap}) {
    if (_queue.length <= 1 || _queueIndex < 0) return null;
    final previous = _queueIndex - 1;
    if (previous >= 0) return previous;
    return wrap ? _queue.length - 1 : null;
  }

  bool get _canAdvance =>
      _nextIndex(wrap: _repeatMode == 1 || _shuffle) != null;
  bool get _canGoPrevious => _previousIndex(wrap: _repeatMode == 1) != null;

  Future<void> _playNextEpisode() async {
    final index = _nextIndex(wrap: _repeatMode == 1 || _shuffle);
    if (index == null) return;
    await _playEpisodeAt(index);
  }

  Future<void> _playPreviousEpisode() async {
    final index = _previousIndex(wrap: _repeatMode == 1);
    if (index == null) return;
    await _playEpisodeAt(index);
  }

  Future<void> _playEpisodeAt(int index) async {
    if (_exiting || index < 0 || index >= _queue.length) return;
    if (index == _queueIndex) {
      await _replay();
      return;
    }
    _autoNextTimer?.cancel();
    final next = _queue[index];
    await _endCurrentSession();
    await _disposeController();
    if (!mounted) return;
    setState(() {
      _episodeId = next.id;
      _taskId = null;
      _title = next.title;
      _coverUrl = next.coverUrl;
      _durationSec = next.durationSec;
      _completionShown = false;
      _locked = false;
      _lockReason = null;
      _queueIndex = index;
      _autoNextRemaining = 0;
      _error = null;
      _mediaUrl = null;
    });
    await _authorize();
  }

  Future<void> _replay() async {
    final controller = _controller;
    if (controller == null) return;
    _autoNextTimer?.cancel();
    _outroHandled = false;
    await controller.seekTo(Duration.zero);
    _playerPositionMs = 0;
    _lastKnownPosition = 0;
    setState(() {
      _completionShown = false;
      _autoNextRemaining = 0;
    });
    await controller.play();
  }

  void _cycleRepeat() {
    final nextMode = (_repeatMode + 1) % 3;
    setState(() => _repeatMode = nextMode);
    final label = switch (nextMode) {
      1 => '列表循环',
      2 => '单集循环',
      _ => '不循环',
    };
    showAppSnack(context, '播放模式：$label');
  }

  void _toggleShuffle() {
    setState(() => _shuffle = !_shuffle);
    showAppSnack(context, _shuffle ? '随机播放已开启' : '随机播放已关闭');
  }

  void _toggleAudioOnly() {
    setState(() => _audioOnly = !_audioOnly);
    showAppSnack(context, _audioOnly ? '已切换到只听模式，画面已收起' : '已恢复视频画面');
  }

  void _setSleepTimer(int minutes) {
    setState(() => _sleepRemainingSec = minutes * 60);
    if (minutes == 0) {
      showAppSnack(context, '已取消定时关闭');
    } else {
      showAppSnack(context, '$minutes 分钟后自动暂停');
    }
  }

  /// 定时关闭的二级选择：原来挂在控制条上的 PopupMenu 搬到这里。
  Future<void> _showSleepPicker() async {
    final minutes = await showAppSheet<int>(
      context: context,
      fallbackTitle: '定时关闭',
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListTile(
              dense: true,
              title: Text(
                '定时关闭',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            for (final m in const [15, 30, 45, 60])
              ListTile(
                dense: true,
                title: Text('$m 分钟后暂停'),
                trailing: _sleepRemainingSec == m * 60
                    ? const Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: UkidsChildColors.progressGreen,
                      )
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(m),
              ),
            ListTile(
              dense: true,
              title: const Text('关闭定时'),
              onTap: () => Navigator.of(sheetContext).pop(0),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (minutes != null && mounted) _setSleepTimer(minutes);
  }

  /// 原版「更多」右侧抽屉面板（严格对齐 `_original_screenshots/set.jfif`）。
  ///
  /// 结构与截图一致：右侧纯白面板 + 半透明遮罩，自上而下是：
  ///   1. 顶部标题行（「更多」 + 右侧「问题反馈」）
  ///   2. 五个圆形功能按钮（只听 / 收藏 / 下载 / 循环 / 锁屏）
  ///   3. 字幕四档胶囊
  ///   4. 画质四档胶囊
  ///   5. 倍速横向刻度条
  Future<void> _showPlaySettings() async {
    final sheetCtx = context;
    final screenWidth = MediaQuery.sizeOf(sheetCtx).width;
    // 面板约占屏宽的 44%，但在大屏（平板）上封顶 420dp，避免又宽又空。
    final panelWidth = math.min(420.0, screenWidth * 0.44);

    // 画质：严格用截图里的四档标签；若有真实多版本则按选中项映射。
    final qualityLabels = const <String>['标清', '高清', '超清', '1080P'];
    // 字幕四档：中文 / 英文 / 双语 / 无字幕（截图默认选中「双语」）。
    const subtitleModes = <String, SubtitleMode>{
      '中文': SubtitleMode.chinese,
      '英文': SubtitleMode.english,
      '双语': SubtitleMode.bilingual,
      '无字幕': SubtitleMode.off,
    };

    await showGeneralDialog<void>(
      context: sheetCtx,
      barrierDismissible: true,
      barrierLabel: '更多',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: context.motion.medium,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.white,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(26),
              bottomLeft: Radius.circular(26),
            ),
            child: SizedBox(
              width: panelWidth,
              height: double.infinity,
              child: _PlaySettingsPanel(
                isAudio: _isAudio,
                audioOnly: _audioOnly,
                favorited: _favorited,
                downloaded: _downloaded,
                repeatMode: _repeatMode,
                subtitleMode: _subtitleMode,
                selectedQuality: _panelQuality,
                speed: _panelSpeed,
                qualityOptions: qualityLabels,
                allowSubtitleToggle: _allowSubtitleToggle,
                hasSubtitles: _subtitleTracks.isNotEmpty,
                onClose: () => Navigator.of(dialogContext).pop(),
                onToggleAudioOnly: () {
                  Navigator.of(dialogContext).pop();
                  _toggleAudioOnly();
                },
                onToggleFavorite: () async {
                  await _toggleFavorite();
                  if (dialogContext.mounted) {
                    setState(() {});
                  }
                },
                onToggleDownload: () async {
                  await _toggleDownload();
                  if (dialogContext.mounted) {
                    setState(() {});
                  }
                },
                onCycleRepeat: () {
                  _cycleRepeat();
                  if (dialogContext.mounted) setState(() {});
                },
                onToggleLock: () {
                  Navigator.of(dialogContext).pop();
                  _openSleepSettings();
                },
                onSelectSubtitle: (mode) => _applySubtitleMode(mode),
                onSelectQuality: (label) => _applyQuality(label),
                onSelectSpeed: (value) => _setSpeed(value),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final offset =
            Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(
              CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
                reverseCurve: Curves.easeInCubic,
              ),
            );
        return SlideTransition(position: offset, child: child);
      },
    );
  }

  /// 收藏 / 取消收藏当前内容（「更多」面板的心形按钮）。
  Future<void> _toggleFavorite() async {
    if (_contentId.isEmpty) return;
    try {
      final data = await LocalApp.instance();
      await data.setFavoriteContent(widget.profileId, _contentId, !_favorited);
      if (!mounted) return;
      setState(() => _favorited = !_favorited);
      showAppSnack(context, _favorited ? '已加入收藏' : '已取消收藏');
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }

  /// 下载 / 删除当前集（「更多」面板的下载按钮）。
  Future<void> _toggleDownload() async {
    final url = _mediaUrl;
    if (_isAudio || url == null || url.isEmpty) return;
    try {
      if (_downloaded) {
        await DownloadService.remove(_episodeId);
        if (!mounted) return;
        setState(() => _downloaded = false);
        showAppSnack(context, '已删除本地文件');
        return;
      }
      await DownloadService.start(
        episodeId: _episodeId,
        title: _title,
        coverUrl: _coverUrl,
        initialUrl: url,
        subtitleUrl: _subtitleTracks.isNotEmpty
            ? _subtitleTracks.first.url
            : null,
      );
      if (!mounted) return;
      setState(() => _downloaded = true);
      showAppSnack(context, '开始下载，完成后可在「我的下载」里离线看');
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }

  /// 打开定时关闭（锁屏）二级选择。「更多」面板里的锁屏按钮复用这个入口。
  Future<void> _openSleepSettings() async {
    await _showSleepPicker();
  }

  /// 应用画质选择。若内容有多版本则真实切换，否则仅更新面板选中态。
  Future<void> _applyQuality(String label) async {
    setState(() => _panelQuality = label);
    // 把「标清/超清」这类展示标签映射回真实画质 code 时尽力匹配。
    if (_mediaOptions.hasVariants) {
      final target = _qualityCodeForLabel(label);
      if (target.isNotEmpty) {
        await _selectMedia(quality: target);
        return;
      }
    }
    if (mounted) {
      showAppSnack(context, '已选择 $label');
    }
  }

  /// 把面板里展示的画质标签映射到真实 `media.quality` 值（尽力而为）。
  String _qualityCodeForLabel(String label) {
    final qs = <String>[];
    for (final line in _mediaOptions.lines) {
      for (final q in line.qualities) {
        if (!qs.contains(q.quality)) qs.add(q.quality);
      }
    }
    for (final code in qs) {
      if (code.toUpperCase().contains(label.toUpperCase()) ||
          label.toUpperCase().contains(code.toUpperCase())) {
        return code;
      }
    }
    return '';
  }

  String _speedLabel(double speed) {
    switch (speed) {
      case 0.75:
        return '0.75× 慢一点';
      case 1.0:
        return '1.0× 正常';
      case 1.25:
        return '1.25× 稍快';
      case 1.5:
        return '1.5× 快一点';
      default:
        return '${speed}×';
    }
  }

  Future<void> _endCurrentSession() async {
    final sessionId = _sessionId;
    if (sessionId == null) return;
    _ticker?.cancel();
    if (_beating) {
      var waited = 0;
      while (_beating && waited < 3000) {
        await Future.delayed(const Duration(milliseconds: 120));
        waited += 120;
      }
    }
    final sendSec = math.min(_pendingSec, 20);
    final position = _positionSec;
    final seq = _seq + 1;
    try {
      // 单机：把最后一段时长结掉（与心跳同一套记账逻辑）。
      await (await LocalApp.instance()).plans.endSession(
        sessionId,
        positionSec: position,
      );
      _seq = seq;
      _pendingSec = math.max(0, _pendingSec - sendSec);
    } catch (_) {}
    _sessionId = null;
  }

  Future<void> _requestExit() async {
    if (_exiting) return;
    if (_completionShown) {
      await _exit();
      return;
    }
    final elapsed = _positionSec;
    final ok = await showConfirmDialog(
      context,
      title: '结束这次观看？',
      message: elapsed > 0
          ? '已经进行 ${durationLabel(elapsed)}。已观看的时长会自动记入今天。'
          : '还没看完，确定离开吗？',
      confirmLabel: '结束观看',
      cancelLabel: '继续看',
    );
    if (ok && mounted) await _exit();
  }

  Future<void> _exit() async {
    if (_exiting) return;
    _autoNextTimer?.cancel();
    setState(() => _exiting = true);
    // 退出流程一定要走完：以前 pause 在「数据源没初始化」时会抛
    // StateError("The data source has not been initialized")，
    // 直接中断后面的结算和 pop，页面就卡在 _exiting = true 退不出去。
    try {
      await _controller?.pause();
    } catch (_) {}
    try {
      await _endCurrentSession();
    } catch (_) {}
    if (!mounted) return;
    _ticker?.cancel();
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final lockMessage = _lockMessage();
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _requestExit();
      },
      child: Scaffold(
        backgroundColor: _isAudio ? const Color(0xFF263C32) : Colors.black,
        body: AnimatedContainer(
          // 视频/音频背景渐变切换。减少动效时直接换色（渐变仍然可见，只是无过渡）。
          duration: context.motion.medium,
          decoration: BoxDecoration(
            gradient: _isAudio
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF1F352B),
                      Color(0xFF2F5040),
                      Color(0xFF1D2E38),
                    ],
                  )
                : null,
            color: _isAudio ? null : Colors.black,
          ),
          child: SafeArea(
            child: Stack(
              children: [
                // 手势层：单击显隐控制条；双击左半屏快退 / 右半屏快进 10s。
                // 音频只保留单击显隐，不接双击 seek。
                Positioned.fill(
                  // 这层是整个播放器的手势底座（单击显隐控制条、双击快进快退）。
                  // 它本身不应该是一个读屏焦点——控制条上的按钮才是——但需要
                  // 把「点空白处可以显隐控制条」这个提示挂上去，否则盲用户永远
                  // 不知道控制条为什么突然消失了。
                  child: Semantics(
                    container: true,
                    label: '视频画面',
                    hint: _audioOnly ? '轻点显示或隐藏控制条' : '轻点显示控制条，双击左侧快退，双击右侧快进',
                    onTap: _toggleControls,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _toggleControls,
                      onDoubleTapDown: _audioOnly
                          ? null
                          : (details) {
                              final w = MediaQuery.sizeOf(context).width;
                              _doubleTapSeek(
                                forward: details.localPosition.dx >= w / 2,
                              );
                            },
                      onDoubleTap: _audioOnly ? null : () {},
                      child: _buildStage(),
                    ),
                  ),
                ),
                // 控制条淡入淡出（“更多”弹层/下拉菜单自己会置顶，不受影响）
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1 : 0,
                      // 控制条淡入淡出：透明度变化不引起前庭不适，保留但缩短。
                      duration: context.motion.overlay,
                      child: _buildControls(),
                    ),
                  ),
                ),
                // 双击 seek 的一次性提示
                if (_seekHint != null)
                  Positioned(
                    top: 90,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _seekHint!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_authorizing)
                  const Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: Colors.white),
                            SizedBox(height: 14),
                            Text(
                              '正在准备播放…',
                              style: TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_error != null && !_locked) _buildErrorOverlay(lockMessage),
                if (_locked) _buildLockOverlay(lockMessage),
                if (_subtitlesOn &&
                    _cues.isNotEmpty &&
                    !_completionShown &&
                    !_locked &&
                    !_authorizing &&
                    _controller != null &&
                    _controller!.isReady)
                  _buildSubtitleOverlay(),
                // 阶段 1.6：点读词气泡（不锁屏、不弹完成页时显示）
                if (_activePointWord != null &&
                    !_locked &&
                    !_completionShown &&
                    !_authorizing)
                  Positioned(
                    right: 20,
                    bottom: _isAudio || _audioOnly ? 210 : 150,
                    child: PointWordBubble(
                      word: _activePointWord!,
                      onDismiss: () {
                        final id = (_activePointWord!['id'] ?? '').toString();
                        setState(() {
                          _dismissedPointWords.add(id);
                          _activePointWord = null;
                        });
                      },
                      onSpeak: () async {
                        final w = _activePointWord!;
                        final text = (w['text'] ?? '').toString();
                        if (text.isEmpty) return;
                        HapticFeedback.selectionClick();
                        // 先停掉播放，否则 TTS 和视频声音会叠在一起
                        final wasPlaying = _playing;
                        if (wasPlaying) await _pause();
                        // 有素材音频优先用素材，否则用 TTS
                        final audioUrl = (w['audioUrl'] ?? '').toString();
                        var ok = false;
                        if (audioUrl.isNotEmpty) {
                          ok = await _playWordAudio(audioUrl);
                        }
                        if (!ok) {
                          ok = await SpeechService.speakWord(text);
                        }
                        if (!mounted) return;
                        if (!ok) {
                          showAppSnack(
                            context,
                            '这台设备没有语音引擎，暂时读不出来',
                            error: true,
                          );
                        }
                        if (wasPlaying) await _playPause();
                      },
                    ),
                  ),
                if (_completionShown) _buildCompletionOverlay(),
                if (_taskBadge) _buildTaskBadge(),
                if (_syncWarning != null) _buildSyncWarning(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _lockMessage() {
    switch (_lockReason) {
      case 'QUIET_HOURS':
        return '现在是休息时段，让眼睛和小脑袋都休息一下吧。';
      case 'SESSION_LIMIT':
        return '这次已经看得够久啦，起来走一走、喝口水吧。';
      case 'TASKS_REQUIRED':
      case 'FREE_PLAY_DISABLED':
        return '今天的核心计划还没完成，先从今日计划开始吧。';
      case 'CONTENT_UNAVAILABLE':
        return '这个内容刚刚被下架了，换一个试试。';
      default:
        return _mediaType == 'audio' ? '今天的音频时间用完啦。' : '今天的动画时间用完啦。';
    }
  }

  Widget _buildStage() {
    final controller = _controller;
    if (_isAudio || _audioOnly) {
      return _AudioStage(
        title: _title,
        coverUrl: _coverUrl,
        playing: _playing,
        // 后台音频时 controller 为 null，用统一访问器取时间和时长
        durationSec: _durationSecSafe,
        positionSec: _positionSec,
        speed: _speed,
      );
    }
    if (controller == null || !controller.isReady) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (_coverUrl.isNotEmpty)
            Opacity(
              opacity: 0.45,
              child: NetworkCover(url: _coverUrl, radius: 0, fit: BoxFit.cover),
            ),
          // 只在真正加载时转圈。这里以前还压了一个大播放图标，
          // 和底部控制条的播放键叠成「两个播放按钮」，画面很乱。
          if (_initializing)
            const Center(
              child: SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Colors.white70,
                ),
              ),
            ),
        ],
      );
    }
    // better_player 自己有一层 AspectRatio + FittedBox，所以填充方式必须通过
    // controller 告诉它：保持比例用视频自身宽高比；裁剪填满用屏幕宽高比。
    final size = MediaQuery.sizeOf(context);
    final screenAspect = size.height > 0 ? size.width / size.height : 16 / 9;
    controller.setOverriddenFit(_fillScreen ? BoxFit.cover : BoxFit.contain);
    controller.setOverriddenAspectRatio(
      _fillScreen ? screenAspect : controller.videoAspectRatio,
    );
    return SizedBox.expand(child: BetterPlayer(controller: controller));
  }

  /// 合并后的全部 cue（来自所有字幕轨）。
  ///
  /// 无论字幕是「分离轨（zh+en 各一份）」还是「单文件双语混排」，「中文 / 英文 /
  /// 双语」四档都统一按 [SubtitleCue.textFor] 取行渲染，无需区分来源形态。
  bool _allCuesLoaded = false;
  bool _hasChineseLines = false;
  bool _hasEnglishLines = false;

  /// 当前可用的字幕档位。
  ///
  /// 只要有字幕轨（哪怕是单文件双语），就按“实际存在哪些语言行”给出档位：
  ///   - 有中文行 → 中文档
  ///   - 有英文行 → 英文档
  ///   - 两者都有 → 双语档
  /// 一条轨都没有时只剩“关闭”。
  List<SubtitleMode> get _availableSubtitleModes {
    if (_subtitleTracks.isEmpty) return const [SubtitleMode.off];
    // 轨道已加载但还没解析出任何 cue（如字幕文件为空/读取失败）时，
    // 退化为“关闭 + 一个默认档”，避免菜单空着没得选。
    if (!_allCuesLoaded) {
      return const [SubtitleMode.off, SubtitleMode.bilingual];
    }
    final modes = <SubtitleMode>[SubtitleMode.off];
    final hasZh = _hasChineseLines;
    final hasEn = _hasEnglishLines;
    if (hasZh && hasEn) {
      modes.insert(0, SubtitleMode.english);
      modes.insert(0, SubtitleMode.bilingual);
      modes.insert(0, SubtitleMode.chinese);
    } else if (hasZh) {
      modes.insert(0, SubtitleMode.chinese);
    } else if (hasEn) {
      modes.insert(0, SubtitleMode.english);
    } else {
      // 有轨但拆不出语言（全是符号等）——给双语档走原文兜底
      modes.insert(0, SubtitleMode.bilingual);
    }
    return modes;
  }

  /// 根据实际解析出的字幕行推断一个合理的初始档位。
  SubtitleMode _inferSubtitleMode() {
    if (!_subtitlesOn) return SubtitleMode.off;
    if (_hasChineseLines && _hasEnglishLines) return SubtitleMode.bilingual;
    if (_hasEnglishLines) return SubtitleMode.english;
    if (_hasChineseLines) return SubtitleMode.chinese;
    return SubtitleMode.off;
  }

  String _modeLabel(SubtitleMode m) {
    switch (m) {
      case SubtitleMode.chinese:
        return '中文';
      case SubtitleMode.english:
        return '英文';
      case SubtitleMode.bilingual:
        return '中英双语';
      case SubtitleMode.off:
        return '关闭字幕';
    }
  }

  /// 切换到某个档位。
  ///
  /// 由于所有字幕轨的 cue 已合并在 [_cues] 里，「中文 / 英文 / 双语」只需切换
  /// 档位，渲染时由 [SubtitleCue.textFor] 按行过滤即可，无需重新加载文件。
  Future<void> _applySubtitleMode(SubtitleMode mode) async {
    if (mode == SubtitleMode.off) {
      setState(() {
        _subtitleMode = SubtitleMode.off;
        _subtitlesOn = false;
      });
      return;
    }

    // 若还没加载过字幕（例如首次进入时默认关闭），按需加载全量 cues。
    if (!_allCuesLoaded && _subtitleTracks.isNotEmpty) {
      await _loadSubtitle(_subtitleTracks.first);
    }

    if (!mounted) return;
    setState(() {
      _subtitleMode = mode;
      _subtitlesOn = _cues.isNotEmpty;
    });
  }

  /// P2：字幕优先读本地缓存（离线也能看），再回退远程。
  ///
  /// 单机模式：字幕地址要么是本机绝对路径，要么是 http(s) 地址（NAS / 网盘）。
  /// 前者直接当文件读，读取失败就当没字幕。
  Future<String> _readSubtitleText(SubtitleTrack track) async {
    final local = await DownloadService.localSubtitlePathFor(
      _episodeId,
      track.lang,
    );
    if (local != null) {
      try {
        return await File(local).readAsString();
      } catch (_) {
        // 本地读失败就回退到原始地址
      }
    }
    final path = track.url;
    if (path.isEmpty) return '';

    // ① 网络字幕（manifest 从 URL 导入时会拼成 https://...）
    //
    // 这里曾经漏了 http 分支：只处理了「本地文件」和「相对路径」，
    // 走到 http 地址时直接 return ''，于是**字幕永远不显示**。
    if (path.startsWith('http://') || path.startsWith('https://')) {
      try {
        final res = await http
            .get(Uri.parse(path))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          // SRT 通常是 UTF-8；中文台标可能是 GBK，所以 allowMalformed。
          return utf8.decode(res.bodyBytes, allowMalformed: true);
        }
      } catch (_) {
        // 网络失败不抛，下方继续尝试本地路径
      }
    }

    // ② 本地文件（离线包 / 已下载的字幕）。
    //
    // 离线资源包导入时字幕 url 会拼成 `file://<解压目录>/xxx.srt`（且被
    // URL 编码，空格/中文会变成 %20/%E7...），而 `dart:io` 的 File 不认
    // `file://` 前缀，必须用 `Uri.parse(...).toFilePath()` 还原成真实路径。
    // 之前这里直接 `File(path)`，导致离线字幕永远读不到（永远不显示）。
    if (!path.startsWith('http://') && !path.startsWith('https://')) {
      try {
        final localPath = path.startsWith('file://')
            ? Uri.parse(path).toFilePath()
            : path;
        return await File(localPath).readAsString();
      } catch (_) {
        // 读不到就当没字幕
      }
    }

    return '';
  }

  SubtitleCue? _cueAt(int milliseconds) {
    for (final cue in _cues) {
      if (cue.start.inMilliseconds > milliseconds) break;
      if (cue.contains(milliseconds)) return cue;
    }
    return null;
  }

  /// 当前档位对应的渲染语言。
  CueLang get _cueLang {
    switch (_subtitleMode) {
      case SubtitleMode.chinese:
        return CueLang.zh;
      case SubtitleMode.english:
        return CueLang.en;
      case SubtitleMode.bilingual:
      case SubtitleMode.off:
        return CueLang.bilingual;
    }
  }

  Widget _buildSubtitleOverlay() {
    return Positioned(
      left: 20,
      right: 20,
      bottom: _isAudio || _audioOnly ? 200 : 132,
      child: IgnorePointer(
        child: Builder(
          builder: (context) {
            if (!_subtitlesOn || _subtitleMode == SubtitleMode.off) {
              return const SizedBox.shrink();
            }
            final cue = _cueAt(_playerPositionMs);
            if (cue == null) return const SizedBox.shrink();
            // 单文件双语里中英行在同一个 cue 内，textFor 按档位取行；
            // 双语时两行之间用换行拼接，渲染时按两行处理。
            final line = cue.textFor(_cueLang).trim();
            if (line.isEmpty) return const SizedBox.shrink();
            final parts = line.split('\n');
            final primary = parts.isNotEmpty ? parts.first : line;
            final secondary = parts.length > 1
                ? parts.sublist(1).join('\n')
                : null;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        primary,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 4),
                          ],
                        ),
                      ),
                      if (secondary != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          secondary,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFE8E8E8),
                            fontSize: 14.5,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                            shadows: [
                              Shadow(color: Colors.black87, blurRadius: 4),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildControls() {
    final controller = _controller;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 14, 16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.65),
                Colors.transparent,
              ],
            ),
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回',
                onPressed: _requestExit,
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title.isEmpty ? '正在播放' : _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isAudio
                          ? '音频熏听'
                          : _audioOnly
                          ? '动画时间 · 只听模式'
                          : '动画时间',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              // 原版：倍速 / 字幕 / 音轨 / 画质统一收进「播放设置」面板，
              // 不在控制条上平铺一堆按钮（见 `_screenshots/2.jpg` 右侧白色面板）。
              IconButton(
                tooltip: '播放设置',
                onPressed: _showPlaySettings,
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        if (!_locked && !_completionShown && !_authorizing)
          _buildBottomBar(controller),
      ],
    );
  }

  /// 极简底部控制条：一行放完 —— 上一集、播放/暂停、进度、下一集。
  ///
  /// 随机/循环/只听/配音/定时/画面填充都收进右上角「播放设置」，
  /// 避免孩子在一堆图标里找不到播放键。
  Widget _buildBottomBar(BetterPlayerController? controller) {
    // 音频走后台 handler，controller 为 null 时也必须渲染控制条，
    // 否则孩子进音频页看不到播放/暂停/进度。
    final hasHandler = _audioHandler != null;
    if (controller == null && !hasHandler) return const SizedBox.shrink();
    final hasQueue = _queue.length > 1;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.78)],
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (hasQueue) ...[
            _circleControl(
              icon: Icons.skip_previous_rounded,
              tooltip: '上一集',
              onTap: _canGoPrevious ? _playPreviousEpisode : null,
            ),
            const SizedBox(width: 8),
          ],
          _circleControl(
            icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            tooltip: _playing ? '暂停' : '播放',
            onTap: _playPause,
            filled: true,
            size: 40,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: controller != null
                ? _PlayerProgress(
                    positionMs: _playerPositionMs,
                    durationMs: _playerDurationMs,
                    onSeek: (position) async {
                      _playerPositionMs = position.inMilliseconds;
                      _lastKnownPosition = position.inSeconds;
                      try {
                        await controller.seekTo(position);
                      } catch (_) {}
                    },
                  )
                : _HandlerProgress(
                    positionSec: _positionSec,
                    durationSec: _durationSecSafe,
                    onSeek: (sec) async {
                      await _audioHandler?.seek(Duration(seconds: sec));
                      _lastKnownPosition = sec;
                      if (mounted) setState(() {});
                    },
                  ),
          ),
          if (hasQueue) ...[
            const SizedBox(width: 8),
            _circleControl(
              icon: Icons.skip_next_rounded,
              tooltip: '下一集',
              onTap: _canAdvance ? _playNextEpisode : null,
            ),
          ],
        ],
      ),
    );
  }

  /// 圆形图标按钮：播放键用实心白底，其余描边，贴近常见播放器的手感。
  Widget _circleControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    bool filled = false,
    double size = 36,
  }) {
    final enabled = onTap != null;
    final fg = filled
        ? context.palette.brandPrimary
        : (enabled ? Colors.white : Colors.white30);
    return Tooltip(
      message: tooltip,
      child: TvFocus(
        borderRadius: 99,
        onTap: onTap,
        semanticLabel: tooltip,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled ? Colors.white : Colors.transparent,
            border: filled
                ? null
                : Border.all(
                    color: Colors.white.withValues(
                      alpha: enabled ? 0.34 : 0.14,
                    ),
                    width: 1.4,
                  ),
          ),
          child: Icon(icon, size: size * 0.52, color: fg),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay(String message) {
    final tasks = _authErrorData?['openTasks'];
    // 阶段 2.4：把原始错误文案翻译成人话 + 可操作建议
    final info = PlaybackError.from(_error ?? message);
    return _OverlayScrim(
      child: SoftCard(
        color: context.palette.surfaceRaised,
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _errorIcon(info.kind),
                size: 44,
                color: context.palette.error,
              ),
              const SizedBox(height: 14),
              Text(
                info.title,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                info.message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              // 技术原文收起来，家长展开才看（排障时有用）
              if ((_error ?? message).isNotEmpty) ...[
                SizedBox(height: 10),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: Text(
                    '技术信息',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.palette.textSecondary,
                    ),
                  ),
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: context.palette.surfaceSecondary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        _error ?? message,
                        style: TextStyle(
                          fontSize: 11,
                          color: context.palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (tasks is List && tasks.isNotEmpty) ...[
                SizedBox(height: 12),
                ...tasks
                    .take(4)
                    .map(
                      (t) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Icon(
                              Icons.radio_button_unchecked,
                              size: 14,
                              color: context.palette.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${t is Map ? t['title'] ?? '' : t}',
                                style: Theme.of(context).textTheme.labelSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
              const SizedBox(height: 18),
              // 网络类额外提供「换线路」——多条线路时才有意义
              if (info.shouldTryAnotherLine &&
                  _mediaOptions.lines.length > 1) ...[
                OutlinedButton.icon(
                  onPressed: _tryAnotherLine,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: Text('换一条线路（${_mediaOptions.lines.length} 条可用）'),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton(
                onPressed: info.retryable
                    ? _authorize
                    : () => Navigator.of(context).maybePop(),
                child: Text(info.action ?? '重试'),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _errorIcon(PlaybackErrorKind kind) => switch (kind) {
    PlaybackErrorKind.network => Icons.wifi_off_rounded,
    PlaybackErrorKind.notFound => Icons.search_off_rounded,
    PlaybackErrorKind.format => Icons.videocam_off_rounded,
    PlaybackErrorKind.auth => Icons.lock_outline_rounded,
    PlaybackErrorKind.quota => Icons.timer_outlined,
    PlaybackErrorKind.concurrency => Icons.devices_other_rounded,
    PlaybackErrorKind.unknown => Icons.movie_filter_outlined,
  };

  /// 阶段 2.4：换一条线路重试。
  Future<void> _tryAnotherLine() async {
    final lines = _mediaOptions.lines;
    if (lines.length < 2) return;
    final idx = lines.indexWhere((l) => l.no == _selectedLineNo);
    final next = lines[(idx + 1) % lines.length];
    setState(() {
      _selectedLineNo = next.no;
      _error = null;
    });
    await _authorize();
  }

  Widget _buildLockOverlay(String message) {
    final canUnlock =
        _lockReason != 'QUIET_HOURS' && _lockReason != 'CONTENT_UNAVAILABLE';
    final isTasks =
        _lockReason == 'TASKS_REQUIRED' || _lockReason == 'FREE_PLAY_DISABLED';
    final tasks = _authErrorData?['openTasks'];
    return _OverlayScrim(
      child: SoftCard(
        color: context.palette.surfaceRaised,
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  color: context.palette.accent.withValues(alpha: 0.24),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isTasks
                      ? Icons.checklist_rounded
                      : _lockReason == 'QUIET_HOURS'
                      ? Icons.nightlight_round
                      : Icons.hourglass_bottom_rounded,
                  size: 36,
                  color: context.palette.brandPrimary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                isTasks
                    ? '先完成今天的小计划'
                    : _lockReason == 'QUIET_HOURS'
                    ? '该休息啦'
                    : '今天的时间到啦',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 8),
              Text(
                _error ?? message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (tasks is List && tasks.isNotEmpty) ...[
                SizedBox(height: 12),
                ...tasks
                    .take(5)
                    .map(
                      (t) => Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            Icon(
                              Icons.circle_outlined,
                              size: 14,
                              color: context.palette.textSecondary,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '${t is Map ? t['title'] ?? '' : t}',
                                style: Theme.of(context).textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
              if (_quota != null && !_quota!.unlimited) ...[
                const SizedBox(height: 12),
                AppProgressBar(
                  value: _quota!.progress,
                  color: mediaColor(_mediaType),
                  height: 7,
                ),
                const SizedBox(height: 5),
                Text(
                  '${_mediaType == 'video' ? '动画' : '音频'}已用 ${minutesLabel(_quota!.usedSec / 60)} / ${minutesLabel((_quota!.dailySec + _quota!.bonusSec) / 60)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
              const SizedBox(height: 18),
              if (canUnlock && !isTasks) ...[
                FilledButton.icon(
                  onPressed: _unlockByParent,
                  icon: const Icon(Icons.lock_open_rounded, size: 19),
                  label: const Text('家长解锁 15 分钟'),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  if (isTasks)
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('去看今日计划'),
                      ),
                    )
                  else
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('先休息一下'),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompletionOverlay() {
    return _OverlayScrim(
      allowBackdropTap: false,
      child: SoftCard(
        color: context.palette.surfaceRaised,
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  // 完成庆祝徽章：金色渐变是**庆祝动画**语义色，深浅共用。
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: context.palette.accent.withValues(alpha: 0.4),
                      blurRadius: 26,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 40,
                  color: context.palette.dataGoldStrong,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '这一集完成啦',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 6),
              Text(
                _isAudio ? '耳朵又旅行了一小段。' : '眼睛和小脑袋都收获满满。',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              if (_autoNextRemaining > 0) ...[
                SizedBox(height: 10),
                Text(
                  '$_autoNextRemaining 秒后自动播放下一集',
                  style: TextStyle(
                    color: context.palette.brandPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (_quota != null) ...[
                SizedBox(height: 12),
                Wrap(
                  spacing: 7,
                  children: [
                    Pill(
                      label: '已用 ${minutesLabel(_quota!.usedSec / 60)}',
                      color: context.palette.brandPrimary,
                      compact: true,
                    ),
                    if (!_quota!.unlimited)
                      Pill(
                        label:
                            '剩余 ${quotaRemainingLabel(_quota!.remainingSec)}',
                        color: context.palette.dataGold,
                        compact: true,
                      ),
                  ],
                ),
              ],
              // 阶段 2.5：观看顺序联动 —— 看完动画推荐同系列的音频
              // （原版的学习理念：先看后听，同一内容换模态再输入一遍）
              if (_relatedAudio != null) ...[
                const SizedBox(height: 14),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _openRelatedAudio,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.lilac.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.lilac.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.lilac.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.headphones_rounded,
                              size: 18,
                              color: context.palette.categoryPurple,
                            ),
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _relatedReason.isEmpty
                                      ? '接着听一遍'
                                      : _relatedReason,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: context.palette.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  _relatedAudio!.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: context.palette.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: context.palette.textSecondary,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _replay,
                      icon: const Icon(Icons.replay_rounded, size: 19),
                      label: const Text('再看一遍'),
                    ),
                  ),
                  if (_canAdvance) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _playNextEpisode,
                        icon: const Icon(Icons.skip_next_rounded, size: 19),
                        label: Text(_autoNextRemaining > 0 ? '立即播放下一集' : '下一集'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              TextButton(onPressed: _exit, child: const Text('收好今天的小进步')),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTaskBadge() {
    return Positioned(
      top: 74,
      right: 18,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          // 任务完成提示的滑入。减少动效时零时长，立即停在 end=1（完全可见）。
          duration: context.motion.medium,
          builder: (context, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: context.motion.slide(Offset(0, (1 - value) * -12)),
              child: child,
            ),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: context.palette.surfaceRaised,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: context.palette.success,
                  size: 20,
                ),
                const SizedBox(width: 7),
                const Text(
                  '今天的任务完成一项',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSyncWarning() {
    return Positioned(
      bottom: 16,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              _syncWarning!,
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
          ),
        ),
      ),
    );
  }
}

/// 视频进度条：位置/时长由 better_player 事件驱动后从父页面传入。
class _PlayerProgress extends StatefulWidget {
  const _PlayerProgress({
    required this.positionMs,
    required this.durationMs,
    required this.onSeek,
  });
  final int positionMs;
  final int durationMs;
  final ValueChanged<Duration> onSeek;

  @override
  State<_PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends State<_PlayerProgress> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final duration = widget.durationMs.toDouble();
    final position = widget.positionMs.toDouble().clamp(
      0.0,
      math.max(0.0, duration),
    );
    final current = (_dragValue ?? position)
        .clamp(0.0, math.max(0.1, duration))
        .toDouble();
    return Row(
      children: [
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4.6,
              activeTrackColor: UkidsChildColors.progressGreen,
              inactiveTrackColor: UkidsChildColors.progressTrack,
              thumbColor: UkidsChildColors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              value: current,
              max: math.max(1.0, duration),
              onChanged: duration <= 0
                  ? null
                  : (v) => setState(() => _dragValue = v),
              onChangeEnd: duration <= 0
                  ? null
                  : (v) {
                      widget.onSeek(Duration(milliseconds: v.round()));
                      if (mounted) setState(() => _dragValue = null);
                    },
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${_time(current)} | ${_time(duration)}',
          style: const TextStyle(color: Colors.white70, fontSize: 11.5),
        ),
      ],
    );
  }

  String _time(double ms) {
    final total = (ms / 1000).round().clamp(0, 359999);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) return '$h:${pad2(m)}:${pad2(s)}';
    return '$m:${pad2(s)}';
  }
}

/// 音频（后台 handler）专用进度条：不依赖视频控制器。
class _HandlerProgress extends StatefulWidget {
  const _HandlerProgress({
    required this.positionSec,
    required this.durationSec,
    required this.onSeek,
  });
  final int positionSec;
  final int durationSec;
  final ValueChanged<int> onSeek;

  @override
  State<_HandlerProgress> createState() => _HandlerProgressState();
}

class _HandlerProgressState extends State<_HandlerProgress> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final duration = widget.durationSec.toDouble();
    final position = widget.positionSec
        .toDouble()
        .clamp(0.0, math.max(0.0, duration))
        .toDouble();
    final current = (_dragValue ?? position)
        .clamp(0.0, math.max(0.1, duration))
        .toDouble();
    return Row(
      children: [
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4.6,
              activeTrackColor: UkidsChildColors.progressGreen,
              inactiveTrackColor: UkidsChildColors.progressTrack,
              thumbColor: UkidsChildColors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              value: current,
              max: math.max(1.0, duration),
              onChanged: duration <= 0
                  ? null
                  : (v) => setState(() => _dragValue = v),
              onChangeEnd: duration <= 0
                  ? null
                  : (v) {
                      widget.onSeek(v.round());
                      if (mounted) setState(() => _dragValue = null);
                    },
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${_time(current)} | ${_time(duration)}',
          style: const TextStyle(color: Colors.white70, fontSize: 11.5),
        ),
      ],
    );
  }

  String _time(double sec) {
    final total = sec.round().clamp(0, 359999);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) return '$h:${pad2(m)}:${pad2(s)}';
    return '$m:${pad2(s)}';
  }
}

class _OverlayScrim extends StatelessWidget {
  const _OverlayScrim({required this.child, this.allowBackdropTap = false});
  final Widget child;
  final bool allowBackdropTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withValues(alpha: 0.52),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: child,
        ),
      ),
    );
  }
}

class _AudioStage extends StatefulWidget {
  const _AudioStage({
    required this.title,
    required this.coverUrl,
    required this.playing,
    required this.durationSec,
    required this.positionSec,
    required this.speed,
  });

  final String title;
  final String coverUrl;
  final bool playing;
  final int durationSec;
  final int positionSec;
  final double speed;

  @override
  State<_AudioStage> createState() => _AudioStageState();
}

class _AudioStageState extends State<_AudioStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 封面外圈的「呼吸光环」是纯装饰循环动画。
    // initState 里拿不到 MediaQuery，只能在这里判断；
    // 系统无障碍设置变化时也会回到这里重新决定是否播放。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _AudioStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  /// 根据「是否在播放」+「是否减少动效」决定呼吸动画跑不跑。
  void _syncAnimation() {
    final shouldRun = widget.playing && !_reduceMotion;
    if (shouldRun && !_animation.isAnimating) {
      _animation.repeat(reverse: true);
    } else if (!shouldRun && _animation.isAnimating) {
      _animation.stop();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final coverSize = math
        .min(size.width * 0.34, size.height * 0.36)
        .clamp(170.0, 320.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: -120,
          bottom: -140,
          child: _AudioGlow(
            size: 380,
            color: AppColors.lilac.withValues(alpha: 0.16),
          ),
        ),
        Positioned(
          right: -100,
          top: -130,
          child: _AudioGlow(
            size: 360,
            color: context.palette.accent.withValues(alpha: 0.12),
          ),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  final t = Curves.easeInOut.transform(_animation.value);
                  return Container(
                    padding: EdgeInsets.all(10 + t * 7),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: context.palette.accent.withValues(
                          alpha: 0.18 + t * 0.18,
                        ),
                        width: 1.6,
                      ),
                    ),
                    child: child,
                  );
                },
                child: Container(
                  width: coverSize,
                  height: coverSize,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(34),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 40,
                        offset: const Offset(0, 18),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: widget.coverUrl.isEmpty
                      ? Container(
                          color: AppColors.lilac.withValues(alpha: 0.4),
                          child: const Icon(
                            Icons.headphones_rounded,
                            size: 64,
                            color: Colors.white70,
                          ),
                        )
                      : NetworkCover(
                          url: widget.coverUrl,
                          radius: 34,
                          icon: Icons.headphones_rounded,
                        ),
                ),
              ),
              const SizedBox(height: 28),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 30),
                child: Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _AudioBars(active: widget.playing),
              const SizedBox(height: 10),
              Text(
                widget.playing ? '正在熏听 · 让耳朵慢慢熟悉英语的节奏' : '已暂停',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AudioGlow extends StatelessWidget {
  const _AudioGlow({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _AudioBars extends StatefulWidget {
  const _AudioBars({required this.active});
  final bool active;

  @override
  State<_AudioBars> createState() => _AudioBarsState();
}

class _AudioBarsState extends State<_AudioBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 音频波形条是装纯装饰的持续循环动画，只能靠它表达「声音在跑」，
    // 但旁边的文字（「正在熏听」/「已暂停」）已完整传达状态，
    // 所以减少动效时可以直接停掉。initState 读不到 MediaQuery，改到这里。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      _controller.stop();
      _controller.value = 0.0;
    } else {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(7, (i) {
            final phase = _controller.value * math.pi * 2 + i * 0.9;
            final height = widget.active
                ? 7 + (math.sin(phase).abs() * 20)
                : 8.0;
            return Container(
              width: 3.4,
              height: height,
              margin: const EdgeInsets.symmetric(horizontal: 2.2),
              decoration: BoxDecoration(
                color: context.palette.accent.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(99),
              ),
            );
          }),
        );
      },
    );
  }
}

/* -------------------------------------------------------------------------- */
/* 「更多」右侧抽屉面板（严格对齐 `_original_screenshots/set.jfif`）          */
/* -------------------------------------------------------------------------- */

/// 面板内选中态通用色（截图指定 #606487）。
const Color _kPanelSelected = Color(0xFF606487);

/// 圆形功能按钮背景色（截图指定 #FF4149）。
const Color _kPanelCircle = Color(0xFF414A69);

/// 面板主文字深灰、次要文字浅灰。
const Color _kPanelInk = Color(0xFF3A3A3A);
const Color _kPanelMuted = Color(0xFF9A9A9A);

/// 播放器「更多」设置面板。
///
/// 组件化拆分，方便后续按截图继续微调；所有交互通过回调上抛到 [_PlayerScreenState]。
class _PlaySettingsPanel extends StatefulWidget {
  const _PlaySettingsPanel({
    required this.isAudio,
    required this.audioOnly,
    required this.favorited,
    required this.downloaded,
    required this.repeatMode,
    required this.subtitleMode,
    required this.selectedQuality,
    required this.speed,
    required this.qualityOptions,
    required this.allowSubtitleToggle,
    required this.hasSubtitles,
    required this.onClose,
    required this.onToggleAudioOnly,
    required this.onToggleFavorite,
    required this.onToggleDownload,
    required this.onCycleRepeat,
    required this.onToggleLock,
    required this.onSelectSubtitle,
    required this.onSelectQuality,
    required this.onSelectSpeed,
  });

  final bool isAudio;
  final bool audioOnly;
  final bool favorited;
  final bool downloaded;
  final int repeatMode;
  final SubtitleMode subtitleMode;
  final String selectedQuality;
  final double speed;
  final List<String> qualityOptions;
  final bool allowSubtitleToggle;
  final bool hasSubtitles;

  final VoidCallback onClose;
  final VoidCallback onToggleAudioOnly;
  final VoidCallback onToggleFavorite;
  final VoidCallback onToggleDownload;
  final VoidCallback onCycleRepeat;
  final VoidCallback onToggleLock;
  final void Function(SubtitleMode) onSelectSubtitle;
  final void Function(String) onSelectQuality;
  final void Function(double) onSelectSpeed;

  @override
  State<_PlaySettingsPanel> createState() => _PlaySettingsPanelState();
}

class _PlaySettingsPanelState extends State<_PlaySettingsPanel> {
  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        // 左右留白约 53px（截图要求），顶部标题区再额外上留 32、下留 33。
        padding: const EdgeInsets.fromLTRB(53, 32, 53, 33),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            const SizedBox(height: 32),
            _buildActionRow(),
            const SizedBox(height: 40),
            _buildSubtitleSection(),
            const SizedBox(height: 40),
            _buildQualitySection(),
            const SizedBox(height: 40),
            _buildSpeedSection(),
          ],
        ),
      ),
    );
  }

  // ── 顶部标题：左「更多」，右「问题反馈」──────────────────────
  Widget _buildHeader() {
    return Row(
      children: [
        const Text(
          '更多',
          style: TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.w700,
            color: _kPanelInk,
          ),
        ),
        const Spacer(),
        GestureDetector(
          onTap: () {},
          behavior: HitTestBehavior.opaque,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.feedback_outlined, size: 22, color: _kPanelMuted),
              SizedBox(width: 6),
              Text('问题反馈', style: TextStyle(fontSize: 18, color: _kPanelMuted)),
            ],
          ),
        ),
      ],
    );
  }

  // ── 五个圆形功能按钮 ───────────────────────────────────────
  Widget _buildActionRow() {
    final actions = <_PanelAction>[
      _PanelAction(
        icon: Icons.headphones,
        label: '只听',
        active: widget.audioOnly,
        onTap: widget.onToggleAudioOnly,
      ),
      _PanelAction(
        icon: widget.favorited ? Icons.favorite : Icons.favorite_border,
        label: '收藏',
        active: widget.favorited,
        onTap: widget.onToggleFavorite,
      ),
      _PanelAction(
        icon: widget.downloaded ? Icons.download_done : Icons.download_outlined,
        label: '下载',
        active: widget.downloaded,
        onTap: widget.onToggleDownload,
      ),
      _PanelAction(
        icon: Icons.repeat,
        label: widget.repeatMode == 0 ? '循环关闭' : '循环',
        active: widget.repeatMode != 0,
        showOffMark: widget.repeatMode == 0,
        onTap: widget.onCycleRepeat,
      ),
      _PanelAction(
        icon: Icons.lock_open,
        label: '锁屏',
        active: false,
        onTap: widget.onToggleLock,
      ),
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [for (final a in actions) _ActionButton(action: a)],
    );
  }

  // ── 字幕四档 ──────────────────────────────────────────────
  Widget _buildSubtitleSection() {
    return _SectionTitle(
      title: '字幕',
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          for (final entry in _subtitleEntries)
            _OptionPill(
              label: entry.$1,
              selected: widget.subtitleMode == entry.$2,
              onTap: widget.allowSubtitleToggle && widget.hasSubtitles
                  ? () => widget.onSelectSubtitle(entry.$2)
                  : null,
            ),
        ],
      ),
    );
  }

  List<(String, SubtitleMode)> get _subtitleEntries => const [
    ('中文', SubtitleMode.chinese),
    ('英文', SubtitleMode.english),
    ('双语', SubtitleMode.bilingual),
    ('无字幕', SubtitleMode.off),
  ];

  // ── 画质四档 ──────────────────────────────────────────────
  Widget _buildQualitySection() {
    return _SectionTitle(
      title: '画质',
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          for (final label in widget.qualityOptions)
            _OptionPill(
              label: label,
              selected: widget.selectedQuality == label,
              onTap: () => widget.onSelectQuality(label),
            ),
        ],
      ),
    );
  }

  // ── 倍速横向刻度条 ────────────────────────────────────────
  Widget _buildSpeedSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '倍速',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            color: _kPanelInk,
          ),
        ),
        const SizedBox(height: 20),
        _SpeedScale(value: widget.speed, onChanged: widget.onSelectSpeed),
      ],
    );
  }
}

/// 分区标题 + 内容。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            color: _kPanelInk,
          ),
        ),
        const SizedBox(height: 18),
        child,
      ],
    );
  }
}

/// 单个圆形功能按钮。
class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.action});
  final _PanelAction action;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: action.onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 86,
            height: 86,
            decoration: BoxDecoration(
              color: _kPanelCircle,
              shape: BoxShape.circle,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(action.icon, color: Colors.white, size: 40),
                if (action.showOffMark)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'off',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: _kPanelCircle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            action.label,
            style: const TextStyle(fontSize: 24, color: _kPanelMuted),
          ),
        ],
      ),
    );
  }
}

/// 圆角胶囊选项（字幕 / 画质）。
class _OptionPill extends StatelessWidget {
  const _OptionPill({required this.label, required this.selected, this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? _kPanelSelected : const Color(0xFFF1F1F4),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 24,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : const Color(0xFF9A9A9A),
          ),
        ),
      ),
    );
  }
}

/// 倍速横向刻度条（0.5–1.2，点击或拖动均可）。
class _SpeedScale extends StatefulWidget {
  const _SpeedScale({required this.value, required this.onChanged});
  final double value;
  final void Function(double) onChanged;

  @override
  State<_SpeedScale> createState() => _SpeedScaleState();
}

class _SpeedScaleState extends State<_SpeedScale> {
  static const _speeds = <double>[0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 60,
      child: LayoutBuilder(
        builder: (context, c) {
          final step = c.maxWidth / (_speeds.length - 1);
          return Stack(
            children: [
              // 滑轨
              Positioned(
                left: 0,
                right: 0,
                top: 8,
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDEDF1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              // 刻度点
              for (var i = 0; i < _speeds.length; i++)
                Positioned(
                  left: step * i - 8,
                  top: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onChanged(_speeds[i]),
                    child: SizedBox(
                      width: 60,
                      height: 60,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          _tick(_speeds[i]),
                          const Spacer(),
                          Text(
                            _speeds[i].toStringAsFixed(1),
                            style: TextStyle(
                              fontSize: 16,
                              color: _isCurrent(_speeds[i])
                                  ? _kPanelSelected
                                  : const Color(0xFFB9B9C2),
                              fontWeight: _isCurrent(_speeds[i])
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  bool _isCurrent(double v) => (v - widget.value).abs() < 0.001;

  Widget _tick(double v) {
    final current = _isCurrent(v);
    return Container(
      width: current ? 20 : 12,
      height: current ? 20 : 12,
      decoration: BoxDecoration(
        color: current ? _kPanelSelected : const Color(0xFFD0D0D8),
        shape: BoxShape.circle,
        boxShadow: current
            ? [BoxShadow(color: Colors.white, blurRadius: 0, spreadRadius: 4)]
            : null,
      ),
    );
  }
}

/// 面板内的一个功能按钮描述。
class _PanelAction {
  const _PanelAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.showOffMark = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool showOffMark;
}
