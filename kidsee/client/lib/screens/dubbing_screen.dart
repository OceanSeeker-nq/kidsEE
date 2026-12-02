import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:better_player/better_player.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';

import '../app_scope.dart';
import '../better_player_adapter.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 剧情配音（阶段 1.7）。
///
/// 玩法：选一段 → 看一遍原片 → 静音重看并跟着说 → 回放对比。
///
/// 为什么不做「合成视频」：
///   2C4G 服务器跑 ffmpeg 合成 1 分钟视频要几十秒，孩子点完要干等。
///   改为存「区间 + 录音」，回放时原片静音 + 录音作音轨，
///   观感一样但**零等待**。
class DubbingScreen extends StatefulWidget {
  const DubbingScreen({
    super.key,
    required this.episodeId,
    required this.episodeTitle,
    required this.mediaUrl,
    this.durationSec = 0,
    this.startSec = 0,
    this.endSec = 0,
  });

  final String episodeId;
  final String episodeTitle;
  final String mediaUrl;
  final int durationSec;

  /// 从播放器带过来的预选区间（可选）
  final int startSec;
  final int endSec;

  @override
  State<DubbingScreen> createState() => _DubbingScreenState();
}

class _DubbingScreenState extends State<DubbingScreen> {
  BetterPlayerController? _video;
  final AudioRecorder _recorder = AudioRecorder();

  int _start = 0;
  late int _end;
  bool _loading = true;
  bool _recording = false;
  bool _uploading = false;
  String? _recordedPath;
  String? _error;
  List<Map<String, dynamic>> _works = [];
  bool _startedInit = false;

  @override
  void initState() {
    super.initState();
    _end = widget.endSec > widget.startSec
        ? widget.endSec
        : (widget.durationSec > 0 ? widget.durationSec.clamp(0, 15) : 15);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_startedInit) {
      _startedInit = true;
      _initVideo();
      _loadWorks();
    }
  }

  Future<void> _initVideo() async {
    final ready = Completer<void>();
    late final BetterPlayerController controller;
    void onEvent(BetterPlayerEvent event) {
      if (!mounted) return;
      switch (event.betterPlayerEventType) {
        case BetterPlayerEventType.initialized:
          if (!ready.isCompleted) ready.complete();
          setState(() {});
          break;
        case BetterPlayerEventType.progress:
          // 播到区间末尾就停，方便反复听同一段。
          final progress = event.parameters?['progress'];
          if (progress is Duration &&
              progress.inSeconds >= _end &&
              controller.isPlayingNow) {
            controller.pause();
            controller.seekTo(Duration(seconds: _start));
          }
          setState(() {});
          break;
        case BetterPlayerEventType.play:
        case BetterPlayerEventType.pause:
          setState(() {});
          break;
        case BetterPlayerEventType.exception:
          _error = event.parameters?['exception']?.toString() ?? '视频加载失败';
          if (!ready.isCompleted) ready.complete();
          setState(() {});
          break;
        default:
          break;
      }
    }

    controller = createBetterPlayerController(
      widget.mediaUrl,
      isFile: false,
      handleLifecycle: true,
      onEvent: onEvent,
    );
    _video = controller;
    try {
      await ready.future.timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (controller.hasErrorNow) {
        throw StateError(controller.errorDescription ?? '视频加载失败');
      }
      // 从区间起点开始
      await controller.seekTo(Duration(seconds: _start));
      setState(() => _loading = false);
    } catch (e) {
      // 先摘掉引用再释放：否则界面会拿着一个已释放的控制器去建 BetterPlayer。
      if (identical(_video, controller)) _video = null;
      try {
        controller.dispose(forceDispose: true);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '视频加载失败：$e';
      });
    }
  }

  Future<void> _loadWorks() async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    try {
      // 单机模式走本地 dubbing_works 表。
      final data = <String, dynamic>{
        'items': await (await localApp(context)).dubbing.list(profile.id),
      };
      if (!mounted) return;
      setState(() {
        _works = (data['items'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } catch (_) {
      /* 列表失败不影响主流程 */
    }
  }

  Future<void> _toggleRecord() async {
    if (_recording) {
      // 停止
      final path = await _recorder.stop();
      if (!mounted) return;
      setState(() {
        _recording = false;
        _recordedPath = path;
      });
      _video?.pause();
      HapticFeedback.mediumImpact();
      return;
    }

    // 开始：先申请权限
    if (!await _recorder.hasPermission()) {
      if (!mounted) return;
      showAppSnack(context, '没有麦克风权限，无法录音', error: true);
      return;
    }
    final dir = await getTemporaryDirectoryPath();
    final path = '$dir/dub_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
    if (!mounted) return;
    setState(() {
      _recording = true;
      _recordedPath = null;
    });
    HapticFeedback.selectionClick();
    // 一边放原片一边录
    _video?.seekTo(Duration(seconds: _start));
    _video?.play();
  }

  Future<String> getTemporaryDirectoryPath() async {
    // 用一个简单稳定的临时目录，避免额外依赖
    final dir = Directory.systemTemp;
    return dir.path;
  }

  Future<void> _upload() async {
    final path = _recordedPath;
    if (path == null) return;
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;

    setState(() => _uploading = true);
    try {
      final local = await localApp(context);
      // 本地先校验区间，再落库。
      final check = local.dubbing.validateClip(_start, _end, 0);
      if (check['error'] != null) {
        if (!mounted) return;
        setState(() => _uploading = false);
        showAppSnack(context, '片段长度不合适（需 3–90 秒）', error: true);
        return;
      }
      // 关键：录音原本在系统临时目录，会被系统清理变成死链。
      // 保存时复制到 App 持久媒体目录，路径才可靠。
      String storedPath = path;
      try {
        final src = File(path);
        if (await src.exists()) {
          final bytes = await src.readAsBytes();
          storedPath = await local.saveMediaBytes(
            'dub_${profile.id}_${DateTime.now().millisecondsSinceEpoch}.m4a',
            bytes,
          );
        }
      } catch (_) {
        // 复制失败就退回原路径（至少当下能听），不阻断保存。
      }
      await local.dubbing.save(
        profileId: profile.id,
        episodeId: widget.episodeId,
        startSec: _start.toDouble(),
        endSec: _end.toDouble(),
        filePath: storedPath,
        title: widget.episodeTitle,
      );
      if (!mounted) return;
      showAppSnack(context, '配音已保存！');
      setState(() {
        _recordedPath = null;
        _uploading = false;
      });
      await _loadWorks();
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  void dispose() {
    _video?.dispose(forceDispose: true);
    _recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 原为 `width >= 900 ? 30 : 16`，改由统一自适应体系给出（compact 16 / 平板起 24+）。
    final pad = Responsive.of(context).pagePadding;
    final clipLen = (_end - _start).clamp(0, 999);

    return Scaffold(
      backgroundColor: context.palette.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: context.palette.textPrimary),
        ),
        title: Text('剧情配音', style: theme.textTheme.headlineSmall),
      ),
      body: _loading
          ? const LoadingView(message: '正在准备片段…')
          : ListView(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
              children: [
                if (_error != null) ...[
                  SoftCard(child: ErrorView(message: _error!, onRetry: _initVideo)),
                  const SizedBox(height: 16),
                ],

                // 视频预览
                if (_video != null)
                  SoftCard(
                    padding: EdgeInsets.zero,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: AspectRatio(
                        aspectRatio: _video!.videoAspectRatio,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            BetterPlayer(controller: _video!),
                            // 录音中显示红点
                            if (_recording)
                              Positioned(
                                top: 12,
                                left: 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: context.palette.error,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.fiber_manual_record, size: 10, color: Colors.white),
                                      SizedBox(width: 5),
                                      Text(
                                        '正在录',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            // 播放按钮
                            if (!_recording)
                              Material(
                                color: Colors.black26,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () {
                                    if (_video!.isPlayingNow) {
                                      _video!.pause();
                                    } else {
                                      _video!.seekTo(Duration(seconds: _start));
                                      _video!.play();
                                    }
                                    setState(() {});
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Icon(
                                      _video!.isPlayingNow
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.white,
                                      size: 32,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                SizedBox(height: 16),

                // 区间选择
                SoftCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.content_cut_rounded, size: 18, color: context.palette.brandPrimary),
                          const SizedBox(width: 8),
                          Text('选择片段', style: theme.textTheme.titleSmall),
                          const Spacer(),
                          Text(
                            '${_fmt(_start)} – ${_fmt(_end)}（$clipLen 秒）',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '片段 3–90 秒最合适。一起看一遍，再静音跟读。',
                        style: theme.textTheme.labelSmall,
                      ),
                      const SizedBox(height: 12),
                      _RangeRow(
                        label: '开始',
                        value: _start,
                        max: widget.durationSec > 0 ? widget.durationSec : 600,
                        onChanged: (v) => setState(() {
                          _start = v;
                          if (_end <= _start + 3) _end = (_start + 3).clamp(0, 9999);
                        }),
                      ),
                      _RangeRow(
                        label: '结束',
                        value: _end,
                        max: widget.durationSec > 0 ? widget.durationSec : 600,
                        onChanged: (v) => setState(() {
                          _end = v;
                          if (_end <= _start + 3) _start = (_end - 3).clamp(0, 9999);
                        }),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 16),

                // 录音按钮
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _recording || _uploading ? null : _toggleRecord,
                        style: FilledButton.styleFrom(
                          backgroundColor: _recording ? context.palette.error : context.palette.brandPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: Icon(
                          _recording ? Icons.stop_rounded : Icons.mic_rounded,
                          size: 20,
                        ),
                        label: Text(_recording ? '说完了，停止' : '开始配音'),
                      ),
                    ),
                  ],
                ),
                if (_recordedPath != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _uploading ? null : _upload,
                          icon: _uploading
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.save_rounded, size: 18),
                          label: Text(_uploading ? '保存中…' : '保存这段配音'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: _uploading
                            ? null
                            : () => setState(() => _recordedPath = null),
                        child: const Text('重录'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),

                // 我的作品
                SectionHeader(
                  title: '我的配音',
                  subtitle: '${_works.length} 段',
                  icon: Icons.movie_creation_rounded,
                ),
                const SizedBox(height: 12),
                if (_works.isEmpty)
                  SoftCard(
                    child: EmptyState(
                      title: '还没有配音作品',
                      message: '选一段喜欢的剧情，录下自己的声音试试。',
                      icon: Icons.mic_none_rounded,
                    ),
                  )
                else
                  for (final w in _works)
        _WorkRow(
          work: w,
          onDeleted: _loadWorks,
          episodeMediaUrl: widget.mediaUrl,
        ),
              ],
            ),
    );
  }

  String _fmt(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _RangeRow extends StatelessWidget {
  const _RangeRow({
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        SizedBox(
          width: 36,
          child: Text(label, style: theme.textTheme.labelSmall),
        ),
        Expanded(
          child: Slider(
            value: value.toDouble().clamp(0, max.toDouble()),
            max: max.toDouble(),
            divisions: max > 0 ? max : null,
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(
          width: 46,
          child: Text(
            '${value}s',
            textAlign: TextAlign.right,
            style: theme.textTheme.labelSmall,
          ),
        ),
      ],
    );
  }
}

/// P1：配音作品回放。
///
/// 之前这里只有一个删除按钮 —— 孩子录完就再也听不到自己的配音了，
/// 而后端 `dubbingAudioUrl()` 全项目零调用。
///
/// 现在给了三个播放模式：
///   - 只听我的：直接放录音
///   - 听原片：从区间起点播原视频（用于对比原声）
///   - 一起听：原片静音播 + 录音作音轨（模拟“配好了”的效果）
class _WorkRow extends StatefulWidget {
  const _WorkRow({
    required this.work,
    required this.onDeleted,
    this.episodeMediaUrl,
  });

  final Map<String, dynamic> work;
  final VoidCallback onDeleted;

  /// 原片地址。为空时只能「只听我的」。
  final String? episodeMediaUrl;

  @override
  State<_WorkRow> createState() => _WorkRowState();
}

class _WorkRowState extends State<_WorkRow> {
  AudioPlayer? _minePlayer;
  BetterPlayerController? _video;
  bool _preparing = false;
  String? _playingMode;

  Map<String, dynamic> get work => widget.work;

  @override
  void dispose() {
    _minePlayer?.dispose();
    _video?.dispose(forceDispose: true);
    super.dispose();
  }

  Future<void> _stopAll() async {
    await _minePlayer?.stop();
    await _video?.pause();
    if (mounted) setState(() => _playingMode = null);
  }

  Future<void> _playMine() async {
    if (_playingMode == 'mine') {
      await _stopAll();
      return;
    }
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    setState(() {
      _preparing = true;
      _playingMode = 'mine';
    });
    try {
      await _video?.pause();
      // 单机：录音就在本机磁盘上（`audioPath`），直接放本地文件。
      final audioPath = asString(work['audioPath']);
      if (audioPath.isEmpty) {
        throw StateError('这段录音找不到了');
      }
      _minePlayer ??= AudioPlayer();
      await _minePlayer!.setFilePath(audioPath);
      await _minePlayer!.play();
    } catch (e) {
      if (mounted) {
        showAppSnack(context, '播放失败：${friendlyError(e)}', error: true);
        setState(() => _playingMode = null);
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  /// 把这段配音（孩子的原录音）另存到家长选的位置。
  ///
  /// 只导出纯录音，不做与原片的混音（混音要 ffmpeg/原生，收益低；
  /// App 内已有「一起听」能直接听到合成效果）。
  Future<void> _saveMine() async {
    final audioPath = asString(work['audioPath']);
    if (audioPath.isEmpty) {
      showAppSnack(context, '这段录音找不到了', error: true);
      return;
    }
    setState(() => _preparing = true);
    try {
      final file = File(audioPath);
      if (!await file.exists()) {
        throw StateError('录音文件已不在本机');
      }
      final bytes = Uint8List.fromList(await file.readAsBytes());
      final ext = _extOf(audioPath);
      // work 里的标题字段就叫 title（见 repo_dubbing._serialize）。
      final rawTitle = asString(work['title']);
      final base = rawTitle.isEmpty ? '配音' : rawTitle;
      final uri = await FilePicker.saveFile(
        fileName: '配音-$base.${ext.isEmpty ? 'm4a' : ext}',
        bytes: bytes,
        mimeType: 'audio/mp4',
        dialogTitle: '保存配音',
      );
      if (!mounted) return;
      if (uri != null) showAppSnack(context, '配音已保存');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '保存失败：${friendlyError(e)}', error: true);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  /// 从文件路径取扩展名（不含点）。没有则返回空串。
  static String _extOf(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// 原片（静音或原声）。
  Future<void> _playOriginal({required bool mute}) async {
    final mode = mute ? 'together' : 'original';
    if (_playingMode == mode) {
      await _stopAll();
      return;
    }
    final url = widget.episodeMediaUrl;
    if (url == null || url.isEmpty) {
      showAppSnack(context, '找不到原片，可能是内容被删掉了', error: true);
      return;
    }
    setState(() {
      _preparing = true;
      _playingMode = mode;
    });
    try {
      await _minePlayer?.stop();
      final start = asInt(work['startSec']);
      final end = asInt(work['endSec']);

      final video = await _ensureOriginalVideo(url);
      await video.setLooping(false);
      await video.setVolume(mute ? 0 : 1);
      await video.seekTo(Duration(seconds: start));
      await video.play();

      // 「一起听」：原片静音 + 录音同步走
      if (mute) {
        final audioPath = asString(work['audioPath']);
        if (audioPath.isNotEmpty) {
          _minePlayer ??= AudioPlayer();
          await _minePlayer!.setFilePath(audioPath);
          await _minePlayer!.play();
        }
      }

      // 到区间末尾自动停（事件监听在 _ensureOriginalVideo 里注册）
      _endSec = end;
    } catch (e) {
      if (mounted) {
        showAppSnack(context, '播放失败：${friendlyError(e)}', error: true);
        setState(() => _playingMode = null);
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  int _endSec = 0;

  /// 复用同一个 better_player 控制器，事件里盯着片段末尾自动停。
  Future<BetterPlayerController> _ensureOriginalVideo(String url) async {
    final existing = _video;
    if (existing != null && existing.betterPlayerDataSource?.url == url) {
      return existing;
    }
    existing?.dispose(forceDispose: true);

    final ready = Completer<void>();
    late final BetterPlayerController controller;
    void onEvent(BetterPlayerEvent event) {
      switch (event.betterPlayerEventType) {
        case BetterPlayerEventType.initialized:
        case BetterPlayerEventType.exception:
          if (!ready.isCompleted) ready.complete();
          break;
        case BetterPlayerEventType.progress:
          final progress = event.parameters?['progress'];
          if (progress is Duration &&
              _endSec > 0 &&
              progress.inSeconds >= _endSec) {
            unawaited(_stopAll());
          }
          break;
        default:
          break;
      }
    }

    controller = createBetterPlayerController(
      url,
      isFile: false,
      handleLifecycle: true,
      onEvent: onEvent,
    );
    _video = controller;
    await ready.future.timeout(const Duration(seconds: 20));
    if (controller.hasErrorNow) {
      throw StateError(controller.errorDescription ?? '视频加载失败');
    }
    return controller;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = asInt(work['startSec']);
    final end = asInt(work['endSec']);
    final title = asString(work['title'], '未命名片段');
    final canPlayOriginal = (widget.episodeMediaUrl ?? '').isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.palette.categoryPurple.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.graphic_eq_rounded, color: context.palette.categoryPurple, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    '$start – $end 秒 · ${end - start} 秒',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            if (_preparing)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              IconButton(
                tooltip: _playingMode == 'mine' ? '停止' : '听我的配音',
                onPressed: _playMine,
                icon: Icon(
                  _playingMode == 'mine'
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_fill_rounded,
                  color: context.palette.categoryPurple,
                  size: 26,
                ),
              ),
            IconButton(
              tooltip: '保存到本地',
              onPressed: _preparing ? null : _saveMine,
              icon: const Icon(Icons.save_alt_rounded, size: 20),
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () async {
                final profile = AppScope.read(context).activeProfile;
                if (profile == null) return;
                try {
                  await (await localApp(context))
                      .dubbing
                      .delete(asString(widget.work['id']), profile.id);
                  widget.onDeleted();
                } catch (e) {
                  if (context.mounted) {
                    showAppSnack(context, friendlyError(e), error: true);
                  }
                }
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 19),
            ),
          ],
            ),
            // 原声对比：只有拿到原片地址时才显示
            if (canPlayOriginal) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _ModeChip(
                      label: '听原片',
                      icon: Icons.movie_rounded,
                      active: _playingMode == 'original',
                      onTap: () => _playOriginal(mute: false),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ModeChip(
                      label: '一起听',
                      icon: Icons.compare_arrows_rounded,
                      active: _playingMode == 'together',
                      onTap: () => _playOriginal(mute: true),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 原声对比模式按钮
class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 12,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: active ? context.palette.categoryPurple.withValues(alpha: 0.18) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? context.palette.categoryPurple : context.palette.borderDefault,
            width: active ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: active ? context.palette.categoryPurple : context.palette.textSecondary),
            SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? context.palette.categoryPurple : context.palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
