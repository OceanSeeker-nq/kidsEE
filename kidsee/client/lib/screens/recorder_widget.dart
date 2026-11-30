import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../motion.dart';
import '../theme.dart';
import '../widgets.dart';
import 'recorder_amplitude.dart';
import 'recorder_feedback.dart';

/// 跟读录音组件：录 → 上传 → 服务端打分 → 回放。
///
/// 设计说明：
///  - 授权、录音、上传失败都只提示、不崩溃；家长可以随时跳过。
///  - Web 端用 record 的浏览器实现（输出 webm/opus），原生端用 m4a。
///  - 打分由服务端规则评分，客户端只上报时长与（可选的）音量/静音占比。
class RecorderWidget extends StatefulWidget {
  const RecorderWidget({
    super.key,
    required this.targetText,
    this.wordId,
    this.episodeId,
    this.onScored,
  });

  final String targetText;
  final String? wordId;
  final String? episodeId;
  final void Function(int score)? onScored;

  @override
  State<RecorderWidget> createState() => _RecorderWidgetState();
}

class _RecorderWidgetState extends State<RecorderWidget> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _recording = false;
  bool _uploading = false;
  String? _error;
  int? _score;
  String _scoreLabel = '';
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  /// B2：真实音量统计。录音时订阅 onAmplitudeChanged，
  /// 汇总成 peak（0–1，最响一瞬）与 silenceRatio（静音帧占比），
  /// 上传时一并交给服务端——否则「开口分」与声音完全无关。
  StreamSubscription<Amplitude>? _ampSub;

  /// 录音期间收集的振幅帧。统计逻辑在 AmplitudeStats 里（可单测）。
  final List<Amplitude> _frames = [];

  @override
  void initState() {
    super.initState();
    _score = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  void _startAmplitude() {
    _frames.clear();
    _ampSub?.cancel();
    try {
      _ampSub = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen(_onAmplitude, onError: (Object _) {});
    } catch (_) {
      // 平台不支持就保持无统计，服务端会给中性分（和以前一样）。
    }
  }

  void _stopAmplitude() {
    _ampSub?.cancel();
    _ampSub = null;
  }

  void _onAmplitude(Amplitude amp) => _frames.add(amp);

  AmplitudeStats get _stats => AmplitudeStats.fromFrames(_frames);

  double? get _silenceRatio => _stats.silenceRatio;

  double? get _peakValue => _stats.peak;

  Future<void> _start() async {
    setState(() {
      _error = null;
      _score = null;
    });
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        setState(() => _error = '没有麦克风权限。请在系统设置里允许录音后再试。');
        return;
      }
      final dir = await getTemporaryDirectory();
      final ext = kIsWeb ? 'webm' : 'm4a';
      final path = '${dir.path}/take_${DateTime.now().millisecondsSinceEpoch}.$ext';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 22050,
        ),
        path: path,
      );
      _startAmplitude();
      setState(() {
        _recording = true;
        _elapsed = Duration.zero;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted) return;
        setState(() => _elapsed += const Duration(milliseconds: 200));
        // 最长 20 秒自动停止，避免孩子一直录
        if (_elapsed.inSeconds >= 20) _stop();
      });
    } catch (e) {
      setState(() => _error = '开始录音失败：$e');
    }
  }

  Future<void> _stop() async {
    _timer?.cancel();
    _stopAmplitude();
    if (!_recording) return;
    setState(() => _recording = false);

    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      setState(() => _error = '结束录音失败：$e');
      return;
    }
    if (path == null || path.isEmpty) {
      setState(() => _error = '没有录到声音，再试一次吧。');
      return;
    }

    await _upload(path);
  }

  Future<void> _upload(String path) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;

    setState(() {
      _uploading = true;
      _error = null;
    });

    try {
      Uint8List bytes;
      if (kIsWeb) {
        // Web 上 record 返回 blob url，用 fetch 取回
        bytes = await _fetchBlobBytes(path);
      } else {
        bytes = await File(path).readAsBytes();
      }
      if (bytes.isEmpty) {
        setState(() {
          _uploading = false;
          _error = '录音是空的，再说一次吧。';
        });
        return;
      }
      // 单机：录音已经在本地磁盘上，规则打分也在本地算（与后端同一套规则）。
      final data = await (await localApp(context)).speaking.save(
        profileId: profile.id,
        targetText: widget.targetText,
        filePath: path,
        durationMs: _elapsed.inMilliseconds,
        // B2：把真实音量统计传给规则评分，否则分数与声音无关
        peak: _peakValue,
        silenceRatio: _silenceRatio,
        wordId: widget.wordId,
        episodeId: widget.episodeId,
      );
      if (!mounted) return;
      final score = asInt(data['score']);
      setState(() {
        _uploading = false;
        _score = score;
        _scoreLabel = _labelFor(score);
      });
      widget.onScored?.call(score);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _error = friendlyError(e);
      });
    }
  }

  /// Web 端从 blob: URL 取回字节。
  Future<Uint8List> _fetchBlobBytes(String url) async {
    // 用 dart:html 不便于条件编译，这里用 record 的 web 实现会给出 blob url，
    // 通过 http 客户端无法直接读 blob:，所以退化为提示上传失败。
    throw UnsupportedError(
      'Web 端录音上传暂未启用，请使用 Android 客户端跟读。',
    );
  }

  String _labelFor(int score) {
    if (score >= 90) return '很棒！';
    if (score >= 75) return '不错哦';
    if (score >= 60) return '通过了';
    return '再大声一点';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_recording) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _PulsingDot(),
              SizedBox(width: 10),
              Text(
                '正在录音 ${_elapsed.inSeconds}s / 20s',
                style: theme.textTheme.titleSmall?.copyWith(color: context.palette.error),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 阶段 1.5：实时波形，孩子能看到自己的声音
          SizedBox(
            height: 52,
            child: LiveWaveform(
              active: _recording,
              elapsed: _elapsed,
              recorder: _recorder,
            ),
          ),
          SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _stop,
            icon: Icon(Icons.stop_rounded),
            label: Text('说完了'),
            style: FilledButton.styleFrom(backgroundColor: context.palette.error),
          ),
        ],
      );
    }

    if (_uploading) {
      return const Row(
        children: [
          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 10),
          Text('正在给你打分…'),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_score != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _score! >= 60
                  ? context.palette.brandSubtle
                  : context.palette.surfaceSecondary,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                // 阶段 1.5：把干巴巴的分数换成逐颗亮起的星级
                StarRating(score: _score!),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _scoreLabel,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: _score! >= 60
                              ? context.palette.brandPrimary
                              : context.palette.textPrimary,
                        ),
                      ),
                      // 明确叫「开口分」，不叫「发音分」——
                      // 我们不评发音准不准，只评有没有好好开口
                      Text(
                        '开口分 $_score',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 12),
        ],
        if (_error != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.palette.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: context.palette.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_error!, style: theme.textTheme.bodySmall),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.mic_rounded),
          label: Text(_score != null ? '再读一次' : '点我开始读'),
        ),
        const SizedBox(height: 6),
        Text(
          '最多可录 20 秒，读完点「说完了」。',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 录音红点脉冲是装饰性循环动画（旁边还有计时文字说明正在录）。
    // 减少动效时完全静止，但不降透明度——红色实心点本身才是「正在录音」的提示。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      _c.stop();
      _c.value = 1.0; // 终态：完全不透明，红点清晰可见
    } else {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: context.palette.error, shape: BoxShape.circle),
      ),
    );
  }
}
