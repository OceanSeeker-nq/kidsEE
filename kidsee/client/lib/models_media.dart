// 阶段 2：剧集多版本媒体 + 课包的数据模型。

int _asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse('$v') ?? fallback;
}

String _asString(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return '$v';
}

bool _asBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == '1' || v.toLowerCase() == 'true';
  return fallback;
}

/// 一个媒体版本（某线路 / 某清晰度 / 某音轨）。
class MediaVariant {
  const MediaVariant({
    required this.id,
    required this.episodeId,
    required this.lineNo,
    required this.lineName,
    required this.quality,
    required this.widthPx,
    required this.heightPx,
    required this.bitrateKbps,
    required this.audioTrack,
    required this.audioTrackName,
    required this.isDefault,
    this.mediaUrl,
    this.mediaPath,
  });

  final String id;
  final String episodeId;
  final int lineNo;
  final String lineName;
  final String quality;
  final int widthPx;
  final int heightPx;
  final int bitrateKbps;
  final String audioTrack;
  final String audioTrackName;
  final bool isDefault;
  final String? mediaUrl;
  final String? mediaPath;

  String get qualityLabel {
    if (widthPx >= 1920) return '1080P';
    if (widthPx >= 1280) return '720P';
    if (widthPx > 0) return '${heightPx}P';
    if (quality.isNotEmpty) return quality;
    return '自动';
  }

  String get audioLabel {
    switch (audioTrack) {
      case 'zh':
        return '中文';
      case 'en':
        return 'English';
      case 'original':
        return '原声';
      default:
        return audioTrackName.isNotEmpty ? audioTrackName : '';
    }
  }

  factory MediaVariant.fromJson(Map<String, dynamic> json) => MediaVariant(
        id: _asString(json['id']),
        episodeId: _asString(json['episodeId']),
        lineNo: _asInt(json['lineNo'], 1),
        lineName: _asString(json['lineName']),
        quality: _asString(json['quality'], 'auto'),
        widthPx: _asInt(json['widthPx']),
        heightPx: _asInt(json['heightPx']),
        bitrateKbps: _asInt(json['bitrateKbps']),
        audioTrack: _asString(json['audioTrack']),
        audioTrackName: _asString(json['audioTrackName']),
        isDefault: _asBool(json['isDefault']),
        mediaUrl: json['mediaUrl'] as String?,
        mediaPath: json['mediaPath'] as String?,
      );
}

/// 播放器的线路/清晰度/音轨选项。
class PlaybackOptions {
  const PlaybackOptions({
    required this.lines,
    required this.audioTracks,
    required this.defaultMediaId,
    required this.hasVariants,
  });

  final List<MediaLine> lines;
  final List<AudioTrackOption> audioTracks;
  final String? defaultMediaId;
  final bool hasVariants;

  static const empty = PlaybackOptions(
    lines: [],
    audioTracks: [],
    defaultMediaId: null,
    hasVariants: false,
  );

  factory PlaybackOptions.fromJson(Map<String, dynamic> json) => PlaybackOptions(
        lines: (json['lines'] as List? ?? [])
            .map((e) => MediaLine.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        audioTracks: (json['audioTracks'] as List? ?? [])
            .map((e) => AudioTrackOption.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        defaultMediaId: json['defaultMediaId'] as String?,
        hasVariants: _asBool(json['hasVariants']),
      );
}

class MediaLine {
  const MediaLine({required this.no, required this.name, required this.qualities});

  final int no;
  final String name;
  final List<MediaQuality> qualities;

  factory MediaLine.fromJson(Map<String, dynamic> json) => MediaLine(
        no: _asInt(json['no'], 1),
        name: _asString(json['name'], '线路 1'),
        qualities: (json['qualities'] as List? ?? [])
            .map((e) => MediaQuality.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class MediaQuality {
  const MediaQuality({
    required this.id,
    required this.quality,
    required this.widthPx,
    required this.heightPx,
    required this.bitrateKbps,
    required this.audioTrack,
    required this.isDefault,
    this.url,
  });

  final String id;
  final String quality;
  final int widthPx;
  final int heightPx;
  final int bitrateKbps;
  final String audioTrack;
  final bool isDefault;

  /// 直接可播放的地址。仅当清晰度来自 m3u8 master playlist 时才有值
  /// （每条码率变体一个地址）；来自 `episode_media` 时为 null，
  /// 走 MediaVariant 的 mediaPath/mediaUrl 解析。
  final String? url;

  String get label {
    if (widthPx >= 1920) return '1080P';
    if (widthPx >= 1280) return '720P';
    if (heightPx > 0) return '${heightPx}P';
    if (quality.isNotEmpty && quality != 'auto') return quality.toUpperCase();
    return '自动';
  }

  factory MediaQuality.fromJson(Map<String, dynamic> json) => MediaQuality(
        id: _asString(json['id']),
        quality: _asString(json['quality'], 'auto'),
        widthPx: _asInt(json['widthPx']),
        heightPx: _asInt(json['heightPx']),
        bitrateKbps: _asInt(json['bitrateKbps']),
        audioTrack: _asString(json['audioTrack']),
        isDefault: _asBool(json['isDefault']),
        url: json['url'] as String?,
      );
}

class AudioTrackOption {
  const AudioTrackOption({required this.code, required this.name});

  final String code;
  final String name;

  String get label {
    switch (code) {
      case 'zh':
        return '中文';
      case 'en':
        return 'English';
      case 'original':
        return '原声';
      default:
        return name.isNotEmpty ? name : code;
    }
  }

  factory AudioTrackOption.fromJson(Map<String, dynamic> json) => AudioTrackOption(
        code: _asString(json['code']),
        name: _asString(json['name']),
      );
}

/* -------------------------------------------------------------------------- */
/* 课包                                                                        */
/* -------------------------------------------------------------------------- */

class CourseStep {
  const CourseStep({
    required this.id,
    required this.stepNo,
    required this.title,
    required this.passScore,
    required this.unlocked,
    required this.done,
    this.episodeId,
    this.episodeTitle,
    this.durationSec = 0,
    this.quiz,
  });

  final String id;
  final int stepNo;
  final String title;
  final int passScore;
  final bool unlocked;
  final bool done;
  final String? episodeId;
  final String? episodeTitle;
  final int durationSec;
  final Map<String, dynamic>? quiz;

  String get statusLabel {
    if (done) return '已完成';
    if (unlocked) return '可以开始';
    return '未解锁';
  }

  factory CourseStep.fromJson(Map<String, dynamic> json) => CourseStep(
        id: _asString(json['id']),
        stepNo: _asInt(json['stepNo'], 1),
        title: _asString(json['title']),
        passScore: _asInt(json['passScore'], 60),
        unlocked: _asBool(json['unlocked']),
        done: _asBool(json['done']),
        episodeId: json['episodeId'] as String?,
        episodeTitle: json['episodeTitle'] as String?,
        durationSec: _asInt(json['durationSec']),
        quiz: json['quiz'] is Map ? Map<String, dynamic>.from(json['quiz'] as Map) : null,
      );
}

class CourseProgress {
  const CourseProgress({
    required this.stepNo,
    required this.status,
    required this.score,
    required this.totalSteps,
    required this.completedSteps,
    required this.percent,
  });

  final int stepNo;
  final String status;
  final int score;
  final int totalSteps;
  final int completedSteps;
  final int percent;

  bool get completed => status == 'completed';

  factory CourseProgress.fromJson(Map<String, dynamic> json) => CourseProgress(
        stepNo: _asInt(json['stepNo']),
        status: _asString(json['status'], 'in_progress'),
        score: _asInt(json['score']),
        totalSteps: _asInt(json['totalSteps']),
        completedSteps: _asInt(json['completedSteps']),
        percent: _asInt(json['percent']),
      );
}

class CourseDetail {
  const CourseDetail({
    required this.id,
    required this.title,
    required this.description,
    required this.unlockMode,
    required this.steps,
    required this.progress,
  });

  final String id;
  final String title;
  final String description;
  final String unlockMode;
  final List<CourseStep> steps;
  final CourseProgress progress;

  bool get isSequential => unlockMode == 'sequential';

  factory CourseDetail.fromJson(Map<String, dynamic> json) => CourseDetail(
        id: _asString(json['id']),
        title: _asString(json['title']),
        description: _asString(json['description']),
        unlockMode: _asString(json['unlockMode'], 'sequential'),
        steps: (json['steps'] as List? ?? [])
            .map((e) => CourseStep.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        progress: CourseProgress.fromJson(
          Map<String, dynamic>.from(json['progress'] as Map? ?? {}),
        ),
      );
}
