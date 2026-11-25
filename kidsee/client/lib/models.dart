import 'package:flutter/material.dart';

int asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse('$v') ?? fallback;
}

double asDouble(dynamic v, [double fallback = 0]) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? fallback;
}

bool asBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == '1' || v.toLowerCase() == 'true';
  return fallback;
}

String asString(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return '$v';
}

Color colorFromHex(String? value, [Color fallback = const Color(0xFF3F8B60)]) {
  if (value == null || value.isEmpty) return fallback;
  var hex = value.replaceFirst('#', '');
  if (hex.length == 6) hex = 'FF$hex';
  final parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) return fallback;
  return Color(parsed);
}

List<String> stringList(dynamic value) {
  if (value is List) return value.map((e) => '$e').toList();
  if (value is String && value.isNotEmpty) {
    return value.split(',').where((e) => e.trim().isNotEmpty).map((e) => e.trim()).toList();
  }
  return const [];
}

class Level {
  const Level({
    required this.id,
    required this.code,
    required this.name,
    required this.stage,
    required this.ageMin,
    required this.ageMax,
    required this.targetVideoMin,
    required this.targetAudioMin,
    required this.wordTarget,
    required this.hoursTarget,
    required this.description,
    this.contentCount = 0,
  });

  final int id;
  final String code;
  final String name;
  final String stage;
  final int ageMin;
  final int ageMax;
  final int targetVideoMin;
  final int targetAudioMin;
  final int wordTarget;
  final int hoursTarget;
  final String description;
  final int contentCount;

  String get ageRange => '$ageMin-$ageMax 岁';
  String get title => '$code · $name';

  factory Level.fromJson(Map<String, dynamic> json) => Level(
        id: asInt(json['id']),
        code: asString(json['external_code'] ?? json['externalCode'], 'P${json['id']}'),
        name: asString(json['name']),
        stage: asString(json['stage']),
        ageMin: asInt(json['age_min'] ?? json['ageMin']),
        ageMax: asInt(json['age_max'] ?? json['ageMax']),
        targetVideoMin: asInt(json['target_video_min'] ?? json['targetVideoMin']),
        targetAudioMin: asInt(json['target_audio_min'] ?? json['targetAudioMin']),
        wordTarget: asInt(json['word_target'] ?? json['wordTarget']),
        hoursTarget: asInt(json['hours_target'] ?? json['hoursTarget']),
        description: asString(json['description']),
        contentCount: asInt(json['contentCount'] ?? json['content_count']),
      );
}

class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.avatar,
    required this.colorValue,
    required this.currentLevelId,
    required this.stars,
    this.birthDate,
    this.level,
  });

  final String id;
  final String name;
  final String avatar;
  final String colorValue;
  final String? birthDate;
  final int currentLevelId;
  final int stars;
  final Level? level;

  Color get color => colorFromHex(colorValue);
  String get levelCode => level?.code ?? 'P$currentLevelId';

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
        id: asString(json['id']),
        name: asString(json['name']),
        avatar: asString(json['avatar'], '🌱'),
        colorValue: asString(json['color'], '#3F8B60'),
        birthDate: json['birthDate'] as String? ?? json['birth_date'] as String?,
        currentLevelId: asInt(json['currentLevelId'] ?? json['current_level_id'], 1),
        stars: asInt(json['stars']),
        level: json['level'] is Map
            ? Level.fromJson(Map<String, dynamic>.from(json['level'] as Map))
            : null,
      );

  Profile copyWith({Level? level, int? stars, int? currentLevelId}) => Profile(
        id: id,
        name: name,
        avatar: avatar,
        colorValue: colorValue,
        birthDate: birthDate,
        currentLevelId: currentLevelId ?? this.currentLevelId,
        stars: stars ?? this.stars,
        level: level ?? this.level,
      );
}

class Quota {
  const Quota({
    required this.mediaType,
    required this.dailySec,
    required this.sessionSec,
    required this.usedSec,
    required this.remainingSec,
    required this.bonusSec,
    required this.dailyMin,
    required this.remainingMin,
    required this.unlimited,
    this.quietStart,
    this.quietEnd,
    this.weekdayQuietStart,
    this.weekdayQuietEnd,
    this.weekendQuietStart,
    this.weekendQuietEnd,
    this.isWeekend = false,
    this.lockMode = 'hard',
    this.quietNow = false,
    this.requireTasksFirst = false,
    this.freePlayEnabled = true,
  });

  final String mediaType;
  final int dailySec;
  final int sessionSec;
  final int usedSec;
  final int remainingSec;
  final int bonusSec;
  final int dailyMin;
  final int remainingMin;
  final bool unlimited;
  final String? quietStart;
  final String? quietEnd;
  final String? weekdayQuietStart;
  final String? weekdayQuietEnd;
  final String? weekendQuietStart;
  final String? weekendQuietEnd;
  final bool isWeekend;
  final String lockMode;
  final bool quietNow;
  final bool requireTasksFirst;
  final bool freePlayEnabled;

  double get progress {
    if (unlimited) return 0;
    final allowance = dailySec + bonusSec;
    if (allowance <= 0) return 0;
    return (usedSec / allowance).clamp(0.0, 1.0);
  }

  String get label => mediaType == 'video' ? '看动画' : '听音频';
  String get unit => mediaType == 'video' ? '视频' : '音频';
  int get usedMin => (usedSec / 60).round();
  int get sessionMin => (sessionSec / 60).round();
  int get allowanceMin => (dailySec + bonusSec) ~/ 60;

  factory Quota.fromJson(Map<String, dynamic> json) => Quota(
        mediaType: asString(json['mediaType'], 'video'),
        dailySec: asInt(json['dailySec']),
        sessionSec: asInt(json['sessionSec']),
        usedSec: asInt(json['usedSec']),
        remainingSec: asInt(json['remainingSec'], -1),
        bonusSec: asInt(json['bonusSec']),
        dailyMin: asInt(json['dailyMin']),
        remainingMin: asInt(json['remainingMin'], -1),
        unlimited: asBool(json['unlimited']),
        quietStart: json['quietStart'] as String?,
        quietEnd: json['quietEnd'] as String?,
        weekdayQuietStart: json['weekdayQuietStart'] as String?,
        weekdayQuietEnd: json['weekdayQuietEnd'] as String?,
        weekendQuietStart: json['weekendQuietStart'] as String?,
        weekendQuietEnd: json['weekendQuietEnd'] as String?,
        isWeekend: asBool(json['isWeekend']),
        lockMode: asString(json['lockMode'], 'hard'),
        quietNow: asBool(json['quietNow']),
        requireTasksFirst: asBool(json['requireTasksFirst']),
        freePlayEnabled: asBool(json['freePlayEnabled'], true),
      );
}

class QuotaPair {
  const QuotaPair({required this.video, required this.audio, required this.date});
  final Quota video;
  final Quota audio;
  final String date;

  factory QuotaPair.fromJson(Map<String, dynamic> json) => QuotaPair(
        video: Quota.fromJson(Map<String, dynamic>.from(json['video'] as Map? ?? {})),
        audio: Quota.fromJson(Map<String, dynamic>.from(json['audio'] as Map? ?? {})),
        date: asString(json['date']),
      );
}

class PlanTask {
  const PlanTask({
    required this.id,
    required this.mediaType,
    required this.role,
    required this.contentId,
    required this.episodeId,
    required this.title,
    required this.coverUrl,
    required this.targetSec,
    required this.required,
    required this.status,
    required this.progressSec,
    required this.progressPct,
    required this.canSwap,
    required this.swapCount,
    this.taskKind = 'watch',
    this.wordCount = 0,
    this.passScore = 60,
    this.targetWord = '',
    this.reason,
  });

  final String id;
  final String mediaType;
  final String role;
  final String contentId;
  final String episodeId;
  final String title;
  final String coverUrl;
  final int targetSec;
  final bool required;
  final String status;
  final int progressSec;
  final int progressPct;
  final bool canSwap;
  final int swapCount;
  final String taskKind;
  final int wordCount;
  final int passScore;

  /// 「说」任务要读的目标词/句（B1）。
  final String targetWord;
  final String? reason;

  bool get done => status == 'completed';
  bool get inProgress => status == 'in_progress';
  int get targetMin => (targetSec / 60).ceil().clamp(1, 999);
  bool get isWordTask => taskKind == 'word';
  bool get isSpeakTask => taskKind == 'speak';
  bool get isMediaTask => taskKind == 'watch' || taskKind == 'listen';

  String get kindLabel {
    switch (taskKind) {
      case 'word':
        return '词汇';
      case 'speak':
        return '开口';
      case 'listen':
        return '音频';
      default:
        return '动画';
    }
  }

  factory PlanTask.fromJson(Map<String, dynamic> json) => PlanTask(
        id: asString(json['id']),
        mediaType: asString(json['mediaType'], 'video'),
        role: asString(json['role'], 'core'),
        contentId: asString(json['contentId']),
        episodeId: asString(json['episodeId']),
        title: asString(json['title']),
        coverUrl: asString(json['coverUrl']),
        targetSec: asInt(json['targetSec']),
        required: asBool(json['required']),
        status: asString(json['status'], 'pending'),
        progressSec: asInt(json['progressSec']),
        progressPct: asInt(json['progressPct']),
        canSwap: asBool(json['canSwap']),
        swapCount: asInt(json['swapCount']),
        taskKind: asString(json['taskKind'], json['mediaType'] == 'audio' ? 'listen' : 'watch'),
        wordCount: asInt(json['wordCount']),
        passScore: asInt(json['passScore'], 60),
        targetWord: asString(json['targetWord']),
        reason: json['reason'] as String?,
      );
}

class DailyPlan {
  const DailyPlan({
    required this.id,
    required this.date,
    required this.status,
    required this.tasks,
    required this.requiredDone,
    required this.requiredCount,
    required this.progressPct,
    this.level,
  });

  final String id;
  final String date;
  final String status;
  final List<PlanTask> tasks;
  final int requiredDone;
  final int requiredCount;
  final int progressPct;
  final Level? level;

  bool get completed => status == 'completed';
  List<PlanTask> get coreTasks => tasks.where((t) => t.required).toList();
  List<PlanTask> get extraTasks => tasks.where((t) => !t.required).toList();

  factory DailyPlan.fromJson(Map<String, dynamic> json) => DailyPlan(
        id: asString(json['id']),
        date: asString(json['date']),
        status: asString(json['status'], 'pending'),
        tasks: (json['tasks'] as List? ?? [])
            .map((e) => PlanTask.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        requiredDone: asInt(json['requiredDone']),
        requiredCount: asInt(json['requiredCount']),
        progressPct: asInt(json['progressPct']),
        level: json['level'] is Map
            ? Level.fromJson(Map<String, dynamic>.from(json['level'] as Map))
            : null,
      );
}

class ContentItem {
  const ContentItem({
    required this.id,
    required this.type,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.coverUrl,
    required this.levelId,
    required this.levelCode,
    required this.stage,
    required this.contentRole,
    required this.category,
    required this.tags,
    required this.episodeCount,
    required this.favorite,
    required this.viewCount,
    this.form = 'series',
    this.audioScene = '',
    this.uValue,
    this.cambridgeLabel = '',
    this.seasonCount = 1,
    this.language = 'zh',
    this.ageMin = 0,
    this.ageMax = 0,
    this.status = 'active',
    this.featured = false,
    this.episodes = const [],
    this.seasons = const [],
  });

  final String id;
  final String type;
  final String title;
  final String subtitle;
  final String description;
  final String coverUrl;
  final int levelId;
  final String levelCode;
  final String stage;
  final String contentRole;
  final String category;
  final List<String> tags;
  final int episodeCount;
  final bool favorite;
  final int viewCount;
  final String form;
  final String audioScene;
  final double? uValue;

  /// 阶段 2.3：剑桥对标文案（例「相当于剑桥 A1 Movers」）
  final String cambridgeLabel;
  final int seasonCount;
  final String language;
  final int ageMin;
  final int ageMax;
  final String status;
  final bool featured;
  final List<Episode> episodes;
  final List<Season> seasons;

  bool get isVideo => type == 'video';
  bool get isCore => contentRole == 'core';
  bool get isFilm => form == 'film';
  bool get isAudioAlbum => form == 'audio_album';
  bool get isCourse => form == 'course';
  bool get isNursery => form == 'nursery';
  String get formLabel {
    switch (form) {
      case 'film':
        return '电影';
      case 'audio_album':
        return '听听';
      case 'course':
        return '课程';
      case 'nursery':
        return '儿歌';
      default:
        return '动画';
    }
  }

  String get sceneLabel {
    switch (audioScene) {
      case 'morning':
        return '叫早';
      case 'bedtime':
        return '哄睡';
      case 'commute':
        return '路上';
      case 'review':
        return '复习';
      default:
        return '';
    }
  }

  int get totalDurationSec => episodes.fold(0, (sum, e) => sum + e.durationSec);

  factory ContentItem.fromJson(Map<String, dynamic> json) => ContentItem(
        id: asString(json['id']),
        type: asString(json['type'], 'video'),
        title: asString(json['title']),
        subtitle: asString(json['subtitle']),
        description: asString(json['description']),
        coverUrl: asString(json['coverUrl']),
        levelId: asInt(json['levelId'], 1),
        levelCode: asString(json['levelCode'], 'P${json['levelId'] ?? 1}'),
        stage: asString(json['stage']),
        form: asString(json['form'], 'series'),
        audioScene: asString(json['audioScene']),
        uValue: json['uValue'] == null ? null : (json['uValue'] as num).toDouble(),
        cambridgeLabel: json['cambridge'] is Map
            ? asString((json['cambridge'] as Map)['label'])
            : '',
        seasonCount: asInt(json['seasonCount'], 1),
        language: asString(json['language'], 'zh'),
        contentRole: asString(json['contentRole'], 'core'),
        category: asString(json['category']),
        tags: stringList(json['tags']),
        episodeCount: asInt(json['episodeCount'] ?? (json['episodes'] as List?)?.length),
        favorite: asBool(json['favorite']),
        viewCount: asInt(json['viewCount']),
        ageMin: asInt(json['ageMin']),
        ageMax: asInt(json['ageMax']),
        status: asString(json['status'], 'active'),
        featured: asBool(json['featured']),
        episodes: (json['episodes'] as List? ?? [])
            .map((e) => Episode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        seasons: (json['seasons'] as List? ?? [])
            .map((e) => Season.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  ContentItem copyWith({bool? favorite}) => ContentItem(
        id: id,
        type: type,
        title: title,
        subtitle: subtitle,
        description: description,
        coverUrl: coverUrl,
        levelId: levelId,
        levelCode: levelCode,
        stage: stage,
        form: form,
        audioScene: audioScene,
        uValue: uValue,
        cambridgeLabel: cambridgeLabel,
        seasonCount: seasonCount,
        language: language,
        contentRole: contentRole,
        category: category,
        tags: tags,
        episodeCount: episodeCount,
        favorite: favorite ?? this.favorite,
        viewCount: viewCount,
        ageMin: ageMin,
        ageMax: ageMax,
        status: status,
        featured: featured,
        episodes: episodes,
        seasons: seasons,
      );
}

class Season {
  const Season({
    required this.id,
    required this.seasonNo,
    required this.title,
    required this.coverUrl,
    required this.description,
    required this.episodeCount,
  });

  final String? id;
  final int seasonNo;
  final String title;
  final String coverUrl;
  final String description;
  final int episodeCount;

  bool get isAll => id == null;

  factory Season.fromJson(Map<String, dynamic> json) => Season(
        id: json['id'] as String?,
        seasonNo: asInt(json['seasonNo'], 1),
        title: asString(json['title'], '全季'),
        coverUrl: asString(json['coverUrl']),
        description: asString(json['description']),
        episodeCount: asInt(json['episodeCount']),
      );
}

class SubtitleTrack {
  const SubtitleTrack({
    required this.id,
    required this.lang,
    required this.label,
    required this.url,
    this.isDefault = false,
  });

  final String id;
  final String lang;
  final String label;
  final String url;
  final bool isDefault;

  factory SubtitleTrack.fromJson(Map<String, dynamic> json) => SubtitleTrack(
        id: asString(json['id']),
        lang: asString(json['lang'], 'zh'),
        label: asString(json['label'], '字幕'),
        url: asString(json['url']),
        isDefault: asBool(json['isDefault']),
      );
}

class Episode {
  const Episode({
    required this.id,
    required this.title,
    required this.durationSec,
    required this.coverUrl,
    required this.progressSec,
    required this.completed,
    this.episodeNo = 0,
    this.status = 'active',
    this.mediaAvailable = true,
    this.subtitleUrl = '',
    this.subtitles = const [],
    this.introEndSec = 0,
    this.outroStartSec = 0,
    this.contentId = '',
    this.contentTitle = '',
    this.mediaType = '',
    this.levelCode = '',
    this.seasonId,
  });

  final String id;
  final String title;
  final int durationSec;
  final String coverUrl;
  final int progressSec;
  final bool completed;
  final int episodeNo;
  final String status;
  final bool mediaAvailable;
  final String subtitleUrl;
  final List<SubtitleTrack> subtitles;
  final int introEndSec;
  final int outroStartSec;
  final String contentId;
  final String contentTitle;
  final String mediaType;
  final String levelCode;
  final String? seasonId;

  String get durationLabel {
    if (durationSec <= 0) return '时长未知';
    final m = durationSec ~/ 60;
    final s = durationSec % 60;
    if (m == 0) return '${s}秒';
    if (s == 0) return '$m分钟';
    return '$m分$s秒';
  }

  factory Episode.fromJson(Map<String, dynamic> json) => Episode(
        id: asString(json['id']),
        title: asString(json['title']),
        durationSec: asInt(json['durationSec']),
        coverUrl: asString(json['coverUrl']),
        progressSec: asInt(json['progressSec']),
        completed: asBool(json['completed']),
        episodeNo: asInt(json['episodeNo']),
        status: asString(json['status'], 'active'),
        mediaAvailable: asBool(json['mediaAvailable'], true),
        subtitleUrl: asString(json['subtitleUrl']),
        subtitles: (json['subtitles'] as List? ?? [])
            .map((e) => SubtitleTrack.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        introEndSec: asInt(json['introEndSec']),
        outroStartSec: asInt(json['outroStartSec']),
        contentId: asString(json['contentId']),
        contentTitle: asString(json['contentTitle']),
        mediaType: asString(json['mediaType']),
        levelCode: asString(json['levelCode']),
        seasonId: json['seasonId'] as String?,
      );
}

class ContinueItem {
  const ContinueItem({
    required this.episodeId,
    required this.episodeTitle,
    required this.contentId,
    required this.contentTitle,
    required this.mediaType,
    required this.positionSec,
    required this.durationSec,
    required this.coverUrl,
  });

  final String episodeId;
  final String episodeTitle;
  final String contentId;
  final String contentTitle;
  final String mediaType;
  final int positionSec;
  final int durationSec;
  final String coverUrl;

  double get progress => durationSec <= 0 ? 0 : (positionSec / durationSec).clamp(0.0, 1.0);

  factory ContinueItem.fromJson(Map<String, dynamic> json) => ContinueItem(
        episodeId: asString(json['episodeId']),
        episodeTitle: asString(json['episodeTitle']),
        contentId: asString(json['contentId']),
        contentTitle: asString(json['contentTitle']),
        mediaType: asString(json['mediaType'], 'video'),
        positionSec: asInt(json['positionSec']),
        durationSec: asInt(json['durationSec']),
        coverUrl: asString(json['coverUrl']),
      );
}

class LevelProgress {
  const LevelProgress({
    required this.level,
    required this.coreCount,
    required this.targetViews,
    required this.views,
    required this.percent,
    this.items = const [],
  });

  final Level? level;
  final int coreCount;
  final int targetViews;
  final int views;
  final int percent;

  /// 每个核心内容的「看了几遍」（阶段 E2：核心三遍追踪）
  final List<CoreProgressItem> items;

  factory LevelProgress.fromJson(Map<String, dynamic> json) => LevelProgress(
        level: json['level'] is Map
            ? Level.fromJson(Map<String, dynamic>.from(json['level'] as Map))
            : null,
        coreCount: asInt(json['coreCount']),
        targetViews: asInt(json['targetViews']),
        views: asInt(json['views']),
        percent: asInt(json['percent']),
        items: (json['items'] as List? ?? [])
            .map((e) => CoreProgressItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// 一个核心内容的三遍进度。
class CoreProgressItem {
  const CoreProgressItem({
    required this.contentId,
    required this.title,
    required this.coverUrl,
    required this.viewCount,
    required this.cappedCount,
    required this.target,
    required this.done,
  });

  final String contentId;
  final String title;
  final String coverUrl;

  /// 实际看了几次（可能超过 3）
  final int viewCount;

  /// 计入进度的次数（封顶 target）
  final int cappedCount;
  final int target;
  final bool done;

  factory CoreProgressItem.fromJson(Map<String, dynamic> json) => CoreProgressItem(
        contentId: asString(json['contentId']),
        title: asString(json['title']),
        coverUrl: asString(json['coverUrl']),
        viewCount: asInt(json['viewCount']),
        cappedCount: asInt(json['cappedCount']),
        target: asInt(json['target'], 3),
        done: asBool(json['done']),
      );
}

class PlaylistSummary {
  const PlaylistSummary({
    required this.id,
    required this.name,
    required this.description,
    required this.coverUrl,
    required this.itemCount,
    required this.totalDurationSec,
    this.locked = false,
    this.updatedAt = '',
  });

  final String id;
  final String name;
  final String description;
  final String coverUrl;
  final int itemCount;
  final int totalDurationSec;
  final bool locked;
  final String updatedAt;

  factory PlaylistSummary.fromJson(Map<String, dynamic> json) => PlaylistSummary(
        id: asString(json['id']),
        name: asString(json['name']),
        description: asString(json['description']),
        coverUrl: asString(json['coverUrl']),
        itemCount: asInt(json['itemCount']),
        totalDurationSec: asInt(json['totalDurationSec']),
        locked: asBool(json['locked']),
        updatedAt: asString(json['updatedAt']),
      );
}

class PlaylistDetail {
  const PlaylistDetail({required this.summary, required this.items});

  final PlaylistSummary summary;
  final List<Episode> items;

  factory PlaylistDetail.fromJson(Map<String, dynamic> json) => PlaylistDetail(
        summary: PlaylistSummary.fromJson(json),
        items: (json['items'] as List? ?? [])
            .map((e) => Episode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class HomeData {
  const HomeData({
    required this.profile,
    required this.level,
    required this.plan,
    required this.quota,
    required this.progress,
    required this.streak,
    required this.recommendations,
    required this.favoritesCount,
    this.continueItem,
    this.nextLevel,
    this.playlists = const [],
    this.homePlaylist,
    this.wordStats,
    this.pendingChallenge,
  });

  final Profile profile;
  final Level level;
  final DailyPlan plan;
  final QuotaPair quota;
  final LevelProgress progress;
  final int streak;
  final List<ContentItem> recommendations;
  final int favoritesCount;
  final ContinueItem? continueItem;
  final Level? nextLevel;
  final List<PlaylistSummary> playlists;
  final PlaylistSummary? homePlaylist;
  final WordStats? wordStats;
  final LevelChallenge? pendingChallenge;

  factory HomeData.fromJson(Map<String, dynamic> json) => HomeData(
        profile: Profile.fromJson(Map<String, dynamic>.from(json['profile'] as Map)),
        level: Level.fromJson(Map<String, dynamic>.from(json['level'] as Map)),
        plan: DailyPlan.fromJson(Map<String, dynamic>.from(json['plan'] as Map)),
        quota: QuotaPair.fromJson(Map<String, dynamic>.from(json['quota'] as Map)),
        progress: LevelProgress.fromJson(Map<String, dynamic>.from(json['progress'] as Map? ?? {})),
        streak: asInt(json['streak']),
        recommendations: (json['recommendations'] as List? ?? [])
            .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        favoritesCount: asInt(json['favoritesCount']),
        continueItem: json['continue'] is Map
            ? ContinueItem.fromJson(Map<String, dynamic>.from(json['continue'] as Map))
            : null,
        nextLevel: json['nextLevel'] is Map
            ? Level.fromJson(Map<String, dynamic>.from(json['nextLevel'] as Map))
            : null,
        playlists: (json['playlists'] as List? ?? [])
            .map((e) => PlaylistSummary.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        homePlaylist: json['homePlaylist'] is Map
            ? PlaylistSummary.fromJson(Map<String, dynamic>.from(json['homePlaylist'] as Map))
            : null,
        wordStats: json['wordStats'] is Map
            ? WordStats.fromJson(Map<String, dynamic>.from(json['wordStats'] as Map))
            : null,
        pendingChallenge: json['pendingChallenge'] is Map
            ? LevelChallenge.fromJson(Map<String, dynamic>.from(json['pendingChallenge'] as Map))
            : null,
      );
}

class HistoryItem {
  const HistoryItem({
    required this.episodeId,
    required this.episodeTitle,
    required this.contentId,
    required this.contentTitle,
    required this.mediaType,
    required this.coverUrl,
    required this.positionSec,
    required this.durationSec,
    required this.updatedAt,
    this.levelCode = '',
  });

  final String episodeId;
  final String episodeTitle;
  final String contentId;
  final String contentTitle;
  final String mediaType;
  final String coverUrl;
  final int positionSec;
  final int durationSec;
  final String updatedAt;
  final String levelCode;

  factory HistoryItem.fromJson(Map<String, dynamic> json) => HistoryItem(
        episodeId: asString(json['episodeId']),
        episodeTitle: asString(json['episodeTitle']),
        contentId: asString(json['contentId']),
        contentTitle: asString(json['contentTitle']),
        mediaType: asString(json['mediaType'], 'video'),
        coverUrl: asString(json['coverUrl']),
        positionSec: asInt(json['positionSec']),
        durationSec: asInt(json['durationSec']),
        updatedAt: asString(json['updatedAt']),
        levelCode: asString(json['levelCode']),
      );
}

class DailyReport {
  const DailyReport({
    required this.date,
    required this.videoMin,
    required this.audioMin,
    required this.completionPct,
    required this.requiredDone,
    required this.requiredCount,
    required this.categories,
    this.plan,
  });

  final String date;
  final double videoMin;
  final double audioMin;
  final int completionPct;
  final int requiredDone;
  final int requiredCount;
  final List<CategoryTime> categories;
  final DailyPlan? plan;

  factory DailyReport.fromJson(Map<String, dynamic> json) => DailyReport(
        date: asString(json['date']),
        videoMin: asDouble(json['videoMin']),
        audioMin: asDouble(json['audioMin']),
        completionPct: asInt(json['completionPct']),
        requiredDone: asInt(json['requiredDone']),
        requiredCount: asInt(json['requiredCount']),
        categories: (json['categories'] as List? ?? [])
            .map((e) => CategoryTime.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        plan: json['plan'] is Map
            ? DailyPlan.fromJson(Map<String, dynamic>.from(json['plan'] as Map))
            : null,
      );
}

class CategoryTime {
  const CategoryTime({required this.mediaType, required this.category, required this.min});
  final String mediaType;
  final String category;
  final double min;

  factory CategoryTime.fromJson(Map<String, dynamic> json) => CategoryTime(
        mediaType: asString(json['mediaType'] ?? json['media_type'], 'video'),
        category: asString(json['category'], '未分类'),
        min: json['min'] != null ? asDouble(json['min']) : asDouble(json['sec']) / 60,
      );
}

class MonthDayReport {
  const MonthDayReport({
    required this.date,
    required this.videoMin,
    required this.audioMin,
    required this.requiredDone,
    required this.requiredCount,
    required this.planStatus,
  });

  final String date;
  final double videoMin;
  final double audioMin;
  final int requiredDone;
  final int requiredCount;
  final String planStatus;

  double get totalMin => videoMin + audioMin;
  bool get completed => requiredCount > 0 && requiredDone >= requiredCount;

  factory MonthDayReport.fromJson(Map<String, dynamic> json) => MonthDayReport(
        date: asString(json['date']),
        videoMin: asDouble(json['videoMin']),
        audioMin: asDouble(json['audioMin']),
        requiredDone: asInt(json['requiredDone']),
        requiredCount: asInt(json['requiredCount']),
        planStatus: asString(json['planStatus'], 'none'),
      );
}

class MonthlyReport {
  const MonthlyReport({
    required this.month,
    required this.days,
    required this.videoMin,
    required this.audioMin,
    required this.completionPct,
    required this.activeDays,
    required this.completedDays,
    required this.streak,
  });

  final String month;
  final List<MonthDayReport> days;
  final double videoMin;
  final double audioMin;
  final int completionPct;
  final int activeDays;
  final int completedDays;
  final int streak;

  factory MonthlyReport.fromJson(Map<String, dynamic> json) {
    final totals = Map<String, dynamic>.from(json['totals'] as Map? ?? {});
    return MonthlyReport(
      month: asString(json['month']),
      days: (json['days'] as List? ?? [])
          .map((e) => MonthDayReport.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      videoMin: asDouble(totals['videoMin']),
      audioMin: asDouble(totals['audioMin']),
      completionPct: asInt(totals['completionPct']),
      activeDays: asInt(totals['activeDays']),
      completedDays: asInt(totals['completedDays']),
      streak: asInt(json['streak']),
    );
  }
}

class WeekDayReport {
  const WeekDayReport({
    required this.date,
    required this.videoMin,
    required this.audioMin,
    required this.completionPct,
    required this.requiredDone,
    required this.requiredCount,
  });

  final String date;
  final double videoMin;
  final double audioMin;
  final int completionPct;
  final int requiredDone;
  final int requiredCount;

  factory WeekDayReport.fromJson(Map<String, dynamic> json) => WeekDayReport(
        date: asString(json['date']),
        videoMin: asDouble(json['videoMin']),
        audioMin: asDouble(json['audioMin']),
        completionPct: asInt(json['completionPct']),
        requiredDone: asInt(json['requiredDone']),
        requiredCount: asInt(json['requiredCount']),
      );
}

class WeeklyReport {
  const WeeklyReport({
    required this.startDate,
    required this.endDate,
    required this.days,
    required this.videoMin,
    required this.audioMin,
    required this.completionPct,
    required this.streak,
    required this.suggestions,
    required this.goalMin,
    required this.goalTotalMin,
    required this.goalPct,
  });

  final String startDate;
  final String endDate;
  final List<WeekDayReport> days;
  final double videoMin;
  final double audioMin;
  final int completionPct;
  final int streak;
  final List<String> suggestions;
  final int goalMin;
  final double goalTotalMin;
  final int goalPct;

  factory WeeklyReport.fromJson(Map<String, dynamic> json) {
    final totals = Map<String, dynamic>.from(json['totals'] as Map? ?? {});
    return WeeklyReport(
      startDate: asString(json['startDate']),
      endDate: asString(json['endDate']),
      days: (json['days'] as List? ?? [])
          .map((e) => WeekDayReport.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      videoMin: asDouble(totals['videoMin']),
      audioMin: asDouble(totals['audioMin']),
      completionPct: asInt(totals['completionPct']),
      streak: asInt(json['streak']),
      suggestions: (json['suggestions'] as List? ?? []).map((e) => '$e').toList(),
      goalMin: asInt(json['goalMin'], 150),
      goalTotalMin: asDouble(json['goalTotalMin'], asDouble(totals['videoMin']) + asDouble(totals['audioMin'])),
      goalPct: asInt(json['goalPct']),
    );
  }
}

String minutesLabel(num minutes) {
  if (minutes <= 0) return '0 分钟';
  if (minutes < 1) return '${(minutes * 60).round()} 秒';
  final rounded = minutes >= 10 ? minutes.round() : (minutes * 10).round() / 10;
  return '$rounded 分钟';
}


/* -------------------------------------------------------------------------- */
/* 阶段 1：单词卡 / 词句库 / 跟读 / 晋级                                        */
/* -------------------------------------------------------------------------- */

class WordItem {
  const WordItem({
    required this.id,
    required this.kind,
    required this.text,
    required this.phonetic,
    required this.meaning,
    required this.example,
    required this.exampleMeaning,
    required this.imageUrl,
    required this.audioUrl,
    required this.levelId,
    required this.category,
    required this.seenCount,
    required this.correctCount,
    required this.reviewStage,
    required this.mastered,
    required this.favorite,
    this.nextReviewDate,
  });

  final String id;
  final String kind;
  final String text;
  final String phonetic;
  final String meaning;
  final String example;
  final String exampleMeaning;
  final String imageUrl;
  final String audioUrl;
  final int levelId;
  final String category;
  final int seenCount;
  final int correctCount;
  final int reviewStage;
  final bool mastered;
  final bool favorite;
  final String? nextReviewDate;

  bool get isSentence => kind == 'sentence';
  bool get isNew => seenCount == 0;

  factory WordItem.fromJson(Map<String, dynamic> json) => WordItem(
        id: asString(json['id']),
        kind: asString(json['kind'], 'word'),
        text: asString(json['text']),
        phonetic: asString(json['phonetic']),
        meaning: asString(json['meaning']),
        example: asString(json['example']),
        exampleMeaning: asString(json['exampleMeaning']),
        imageUrl: asString(json['imageUrl']),
        audioUrl: asString(json['audioUrl']),
        levelId: asInt(json['levelId'], 1),
        category: asString(json['category']),
        seenCount: asInt(json['seenCount']),
        correctCount: asInt(json['correctCount']),
        reviewStage: asInt(json['reviewStage']),
        mastered: asBool(json['mastered']),
        favorite: asBool(json['favorite']),
        nextReviewDate: json['nextReviewDate'] as String?,
      );

  WordItem copyWith({bool? favorite, bool? mastered, int? reviewStage}) => WordItem(
        id: id,
        kind: kind,
        text: text,
        phonetic: phonetic,
        meaning: meaning,
        example: example,
        exampleMeaning: exampleMeaning,
        imageUrl: imageUrl,
        audioUrl: audioUrl,
        levelId: levelId,
        category: category,
        seenCount: seenCount,
        correctCount: correctCount,
        reviewStage: reviewStage ?? this.reviewStage,
        mastered: mastered ?? this.mastered,
        favorite: favorite ?? this.favorite,
        nextReviewDate: nextReviewDate,
      );
}

class WordStats {
  const WordStats({
    required this.total,
    required this.mastered,
    required this.learning,
    required this.due,
  });

  final int total;
  final int mastered;
  final int learning;
  final int due;

  double get masteredPct => total == 0 ? 0 : mastered / total;

  factory WordStats.fromJson(Map<String, dynamic> json) => WordStats(
        total: asInt(json['total']),
        mastered: asInt(json['mastered']),
        learning: asInt(json['learning']),
        due: asInt(json['due']),
      );
}

class RecordingItem {
  const RecordingItem({
    required this.id,
    required this.targetText,
    required this.durationMs,
    required this.score,
    required this.url,
    required this.createdAt,
    this.wordId,
  });

  final String id;
  final String targetText;
  final int durationMs;
  final int score;
  final String url;
  final String createdAt;
  final String? wordId;

  String get scoreLabel {
    if (score >= 90) return '很棒';
    if (score >= 75) return '不错';
    if (score >= 60) return '通过';
    return '再试试';
  }

  factory RecordingItem.fromJson(Map<String, dynamic> json) => RecordingItem(
        id: asString(json['id']),
        targetText: asString(json['targetText']),
        durationMs: asInt(json['durationMs']),
        score: asInt(json['score']),
        url: asString(json['url']),
        createdAt: asString(json['createdAt']),
        wordId: json['wordId'] as String?,
      );
}

class LevelChallenge {
  const LevelChallenge({
    required this.id,
    required this.fromLevelId,
    required this.toLevelId,
    required this.status,
    required this.triggerReason,
    this.fromLevelCode,
    this.toLevelCode,
  });

  final String id;
  final int fromLevelId;
  final int toLevelId;
  final String status;
  final String triggerReason;
  final String? fromLevelCode;
  final String? toLevelCode;

  bool get pending => status == 'pending';

  factory LevelChallenge.fromJson(Map<String, dynamic> json) => LevelChallenge(
        id: asString(json['id']),
        fromLevelId: asInt(json['fromLevelId'], 1),
        toLevelId: asInt(json['toLevelId'], 1),
        status: asString(json['status'], 'pending'),
        triggerReason: asString(json['triggerReason']),
        fromLevelCode: json['fromLevelCode'] as String?,
        toLevelCode: json['toLevelCode'] as String?,
      );
}

/* -------------------------------------------------------------------------- */
/* 阶段 2：主题合集                                                            */
/* -------------------------------------------------------------------------- */

class CollectionSummary {
  const CollectionSummary({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.coverUrl,
    required this.icon,
    required this.itemCount,
    this.status = 'active',
  });

  final String id;
  final String title;
  final String subtitle;
  final String description;
  final String coverUrl;
  final String icon;
  final int itemCount;
  final String status;

  factory CollectionSummary.fromJson(Map<String, dynamic> json) => CollectionSummary(
        id: asString(json['id']),
        title: asString(json['title']),
        subtitle: asString(json['subtitle']),
        description: asString(json['description']),
        coverUrl: asString(json['coverUrl']),
        icon: asString(json['icon']),
        itemCount: asInt(json['itemCount']),
        status: asString(json['status'], 'active'),
      );
}

class CollectionItem {
  const CollectionItem({
    required this.itemId,
    required this.contentId,
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.mediaType,
    required this.levelCode,
    required this.durationSec,
    this.episodeId,
    this.category = '',
    this.episodeNo = 0,
  });

  final String itemId;
  final String contentId;
  final String? episodeId;
  final String title;
  final String subtitle;
  final String coverUrl;
  final String mediaType;
  final String levelCode;
  final int durationSec;
  final String category;
  final int episodeNo;

  bool get isVideo => mediaType == 'video';

  factory CollectionItem.fromJson(Map<String, dynamic> json) => CollectionItem(
        itemId: asString(json['itemId']),
        contentId: asString(json['contentId']),
        episodeId: json['episodeId'] as String?,
        title: asString(json['title']),
        subtitle: asString(json['subtitle']),
        coverUrl: asString(json['coverUrl']),
        mediaType: asString(json['mediaType'], 'video'),
        levelCode: asString(json['levelCode']),
        durationSec: asInt(json['durationSec']),
        category: asString(json['category']),
        episodeNo: asInt(json['episodeNo']),
      );
}

class CollectionDetail {
  const CollectionDetail({required this.summary, required this.items});

  final CollectionSummary summary;
  final List<CollectionItem> items;

  factory CollectionDetail.fromJson(Map<String, dynamic> json) => CollectionDetail(
        summary: CollectionSummary.fromJson(json),
        items: (json['items'] as List? ?? [])
            .map((e) => CollectionItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}
