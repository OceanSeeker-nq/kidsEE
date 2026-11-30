/// manifest 解析与校验（单机版）。
///
/// 这是 `server/src/resources.js` 的 Dart 翻译版，保持**完全相同的规则**：
///   - 校验项一致（必填字段、level 范围、同一 content 内剧集唯一……）
///   - 路径解析规则一致（相对路径拼 baseUrl）
///   - 幂等策略一致（按 id/title upsert）
///
/// 差异只有一处：不再需要 HTTP 可达性抽查可以保留（Dart 也能 fetch），
/// 但**默认关闭**——单机导入时网络可能不可用，检查会误报。
library;

import 'dart:convert';

/// manifest 里的一条内容。
class ManifestContent {
  ManifestContent({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.type = 'video',
    this.language = 'en',
    this.level,
    this.category = '',
    this.cover = '',
    this.episodes = const [],
  });

  final String id;
  final String title;
  final String subtitle;
  final String type;
  final String language;
  final int? level;
  final String category;
  final String cover;
  final List<ManifestEpisode> episodes;
}

/// manifest 里的一集。
class ManifestEpisode {
  ManifestEpisode({
    required this.title,
    this.video = '',
    this.subtitle = '',
    this.subtitleLang = '',
    this.cover = '',
    this.durationSec = 0,
  });

  final String title;
  final String video;
  final String subtitle;

  /// 字幕语言：`zh` / `en` / `bilingual`。
  /// 空串表示未指定，导入时回退到 `en` —— 单文件双语字幕可据此让播放器
  /// “中文/英文/双语”四档都能拆（见 `subtitles.dart` 的行级判定）。
  final String subtitleLang;

  final String cover;
  final int durationSec;
}

/// 把字幕语言归一成 `zh` / `en` / `bilingual`。
///
/// 接受常见写法（大小写、`中`/`英`/`中英`/`dual`等），非法或空返回空串。
String normalizeSubtitleLang(dynamic value) {
  final s = (value ?? '').toString().trim().toLowerCase();
  if (s.isEmpty) return '';
  if (s == 'bilingual' || s == 'dual' || s == '中英' || s == '双语' || s == '中英双语') {
    return 'bilingual';
  }
  if (s == 'zh' || s == 'cn' || s == 'chinese' || s == '中' || s == '中文') {
    return 'zh';
  }
  if (s == 'en' || s == 'english' || s == '英' || s == '英文') {
    return 'en';
  }
  return '';
}

/// manifest 里的一个词。
class ManifestWord {
  ManifestWord({
    required this.text,
    this.meaning = '',
    this.phonetic = '',
    this.level,
    this.cambridge = '',
    this.kind = 'word',
    this.image = '',
    this.audio = '',
    this.atSec = 0,
  });

  final String text;
  final String meaning;
  final String phonetic;
  final int? level;
  final String cambridge;
  final String kind;
  final String image;
  final String audio;
  final int atSec;
}

/// manifest 里的一条排课。
class ManifestScheduleItem {
  ManifestScheduleItem({
    required this.level,
    required this.day,
    this.seq = 1,
    required this.episode,
    this.content = '',
    this.totalMin = 0,
  });

  final int level;
  final int day;
  final int seq;
  final String episode;

  /// 内容 id。**同名剧集时必须填**才能准确定位。
  final String content;
  final int totalMin;
}

/// 解析结果。
class ManifestParseResult {
  ManifestParseResult({
    required this.ok,
    required this.errors,
    required this.warnings,
    this.manifest,
    this.stats = const {},
  });

  final bool ok;
  final List<String> errors;
  final List<String> warnings;
  final ParsedManifest? manifest;
  final Map<String, int> stats;
}

/// 解析成功的 manifest。
class ParsedManifest {
  ParsedManifest({
    required this.name,
    required this.baseUrl,
    required this.contents,
    required this.words,
    required this.schedule,
  });

  final String name;
  final String baseUrl;
  final List<ManifestContent> contents;
  final List<ManifestWord> words;
  final List<ManifestScheduleItem> schedule;
}

/* ================================================================== */
/* 工具函数                                                           */
/* ================================================================== */

/// 从 manifest 的 URL 推出「素材根目录」。
///
/// 很多现成的资源站（比如 `https://oss.example.cn/2021/P1/manifest.json`）
/// 的清单里**不写 baseUrl**，所有路径都是相对自己的：
///
/// ```json
/// { "contents": [{ "episodes": [{ "video": "hls/a/index.m3u8" }] }] }
/// ```
///
/// 不推导的话这些相对路径会被原样写进库，播放器拿去当网址解析必然失败。
/// 规则：取 manifest 地址去掉最后一段路径，所以
/// `https://host/2021/P1/manifest.json` → `https://host/2021/P1`。
/// 不是 http(s) 地址时返回空串（离线包 / 本地文件不走这条逻辑）。
String baseUrlFromManifestUrl(String? manifestUrl) {
  final s = (manifestUrl ?? '').trim();
  if (s.isEmpty) return '';
  final uri = Uri.tryParse(s);
  if (uri == null || !uri.hasAuthority) return '';
  if (uri.scheme != 'http' && uri.scheme != 'https') return '';
  final path = uri.path;
  final cut = path.lastIndexOf('/');
  // 没有目录部分（`https://host/manifest.json`）→ 根目录，空串即可
  // （`resolveUrl('', p)` 会把 p 原样返回，调用方不会因此拼出错地址）。
  if (cut <= 0) return '';
  return '${uri.scheme}://${uri.authority}${path.substring(0, cut)}';
}

/// manifest 里是否指定了「素材根目录」。
///
/// 空串 / `.` / `file://` / `/` 都属于「没指定」——离线资源包和本机路径
/// 都靠这条判断，网络清单则应该走 [baseUrlFromManifestUrl] 自动推导。
bool isExplicitBaseUrl(String baseUrl) {
  final s = baseUrl.trim();
  if (s.isEmpty) return false;
  if (s == '.') return false;
  if (s.startsWith('file://')) return false;
  if (s.startsWith('/')) return false;
  return RegExp(r'^https?://', caseSensitive: false).hasMatch(s);
}

/// 计算一份 manifest 最终使用的素材根目录。
///
/// 优先级：**manifest 自己写的 baseUrl** > 从 manifest 地址推导。
/// 两者都没有（离线包 / 纯本地）时返回空串，交给 file:// 拼接逻辑处理。
String effectiveBaseUrl(String rawBaseUrl, {String? manifestUrl}) {
  if (isExplicitBaseUrl(rawBaseUrl)) return rawBaseUrl.trim();
  if (rawBaseUrl.trim().startsWith('file://')) return rawBaseUrl.trim();
  return baseUrlFromManifestUrl(manifestUrl);
}

/// 媒体路径是不是 HLS 播放列表。
///
/// 判定顺序：
///   1. 已经是 `.m3u8` → 是
///   2. 目录里带 `hls/` 且最后一段没有扩展名（`hls/x/index`）→ 是
///   3. 其他 → 不是（`.mp4` / `.mp3` 等交给播放器直读）
bool looksLikeHlsPath(String path) {
  final s = path.trim();
  if (s.isEmpty) return false;
  if (s.toLowerCase().split('?').first.endsWith('.m3u8')) return true;
  final lower = s.toLowerCase().split('?').first;
  final segs = lower.split('/');
  if (!lower.contains('hls/') && !lower.contains('/hls')) return false;
  final last = segs.isEmpty ? '' : segs.last;
  return !last.contains('.');
}

/// 把相对路径拼到 baseUrl 上。
///
/// 规则与后端 `resolveUrl()` 一致：
///   - 已是 http(s) → 原样
///   - 以 / 开头 → 取 baseUrl 的 origin
///   - 其他 → 拼在 baseUrl 后
String resolveUrl(String baseUrl, String path) {
  final s = path.trim();
  if (s.isEmpty) return '';
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) return s;

  if (s.startsWith('/')) {
    final uri = Uri.tryParse(baseUrl);
    if (uri != null && uri.hasAuthority) {
      return '${uri.scheme}://${uri.authority}$s';
    }
    return s;
  }

  if (baseUrl.isEmpty) return s;
  return baseUrl.endsWith('/') ? '$baseUrl$s' : '$baseUrl/$s';
}

/// level 统一成 1–24。接受 1 / "1" / "P1"。非法返回 null。
int? normalizeLevel(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim().toUpperCase();
  if (s.isEmpty) return null;
  final m = RegExp(r'^P?(\d{1,2})$').firstMatch(s);
  if (m == null) return null;
  final n = int.tryParse(m.group(1)!);
  if (n == null || n < 1 || n > 24) return null;
  return n;
}

/// 生成稳定的 slug（用于缺省 id）。
String slugOf(String s) {
  final cleaned = s
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return cleaned.isEmpty ? 'item' : cleaned.substring(0, cleaned.length > 60 ? 60 : cleaned.length);
}

const int kMaxManifestBytes = 8 * 1024 * 1024;

/* ================================================================== */
/* 解析                                                               */
/* ================================================================== */

/// 解析 manifest 文本。
///
/// 校验规则与后端 `parseManifest()` 完全一致：
///   - 顶层必须是对象
///   - version 必须是 1
///   - baseUrl 必须是 http(s)
///   - content 必须有 title，id 不能重复
///   - **同一个 content 内**剧集标题必须唯一
///   - 不同 content 之间允许同名剧集
///   - word 必须有 text
///   - schedule 的 level/day 必须合法
///
/// [manifestUrl] 是这份 manifest 的来源地址（从网址导入 / 点同步时传）。
/// 清单自己没写 baseUrl 时，用它推导素材根目录，否则里面的相对路径
/// （`hls/x/index.m3u8`）会被当成相对路径写进库，播放器根本打不开。
ManifestParseResult parseManifest(String text, {String? manifestUrl}) {
  final errors = <String>[];
  final warnings = <String>[];

  if (text.trim().isEmpty) {
    return ManifestParseResult(ok: false, errors: ['manifest 是空的'], warnings: warnings);
  }
  if (utf8.encode(text).length > kMaxManifestBytes) {
    return ManifestParseResult(
      ok: false,
      errors: ['manifest 太大（超过 ${kMaxManifestBytes ~/ 1024 ~/ 1024}MB）'],
      warnings: warnings,
    );
  }

  dynamic raw;
  try {
    raw = jsonDecode(text);
  } catch (e) {
    return ManifestParseResult(
      ok: false,
      errors: ['JSON 解析失败：$e'],
      warnings: warnings,
    );
  }

  if (raw is! Map) {
    return ManifestParseResult(
      ok: false,
      errors: ['manifest 必须是一个 JSON 对象'],
      warnings: warnings,
    );
  }

  final map = Map<String, dynamic>.from(raw);

  // version
  final version = map['version'];
  if (version != null && version != 1) {
    errors.add('不支持的 version：$version（当前只支持 1）');
  }

  // baseUrl
  //
  // 离线资源包（.kidsee）里没有 baseUrl，或写成 `.` / `file://...`，
  // 这三种都合法：路径在导入时会被拼成 `file://<解压目录>/<相对路径>`。
  // 网络版则必须是 http(s)。
  final rawBaseUrl = (map['baseUrl'] ?? '').toString().trim();
  final baseUrlIsLocal = rawBaseUrl.isEmpty ||
      rawBaseUrl == '.' ||
      rawBaseUrl.startsWith('file://') ||
      rawBaseUrl.startsWith('/');
  if (!baseUrlIsLocal && !RegExp(r'^https?://', caseSensitive: false).hasMatch(rawBaseUrl)) {
    errors.add('baseUrl 必须是 http(s) 地址（或留空表示离线资源包），当前是「$rawBaseUrl」');
  }
  // 清单没写 baseUrl（很多资源站就是这样）时，用清单自己的地址反推根目录。
  final baseUrl = effectiveBaseUrl(rawBaseUrl, manifestUrl: manifestUrl);

  final rawContents = map['contents'];
  final rawWords = map['words'];
  final rawSchedule = map['schedule'];

  final contentList = rawContents is List ? rawContents : const [];
  final wordList = rawWords is List ? rawWords : const [];
  final scheduleList = rawSchedule is List ? rawSchedule : const [];

  if (contentList.isEmpty && wordList.isEmpty) {
    warnings.add('manifest 里既没有 contents 也没有 words，导入后不会有任何内容。');
  }

  // ---- contents ----
  final contents = <ManifestContent>[];
  final seenIds = <String>{};
  final allEpisodeTitles = <String>{};
  var episodeCount = 0;

  for (var i = 0; i < contentList.length; i++) {
    final where = 'contents[$i]';
    final c = contentList[i];
    if (c is! Map) {
      errors.add('$where 不是对象');
      continue;
    }
    final cm = Map<String, dynamic>.from(c);

    final title = (cm['title'] ?? '').toString().trim();
    if (title.isEmpty) {
      errors.add('$where 缺少 title');
      continue;
    }

    final idRaw = (cm['id'] ?? '').toString().trim();
    final id = idRaw.isNotEmpty ? idRaw : slugOf(title);
    if (seenIds.contains(id)) {
      errors.add('$where 的 id「$id」与前面重复');
      continue;
    }
    seenIds.add(id);

    final type = (cm['type'] ?? 'video').toString();
    if (type != 'video' && type != 'audio') {
      errors.add('$where 的 type 只能是 video 或 audio');
    }

    final levelRaw = cm['level'];
    int? level;
    if (levelRaw != null) {
      level = normalizeLevel(levelRaw);
      if (level == null) {
        errors.add('$where 的 level 非法：「$levelRaw」（应为 1–24 或 P1–P24）');
      }
    }

    // episodes（同一 content 内标题必须唯一）
    final rawEps = cm['episodes'];
    final eps = <ManifestEpisode>[];
    final localTitles = <String>{};

    if (rawEps is List) {
      for (var j = 0; j < rawEps.length; j++) {
        final w = '$where.episodes[$j]';
        final e = rawEps[j];
        if (e is! Map) {
          errors.add('$w 不是对象');
          continue;
        }
        final em = Map<String, dynamic>.from(e);
        final et = (em['title'] ?? '').toString().trim();
        if (et.isEmpty) {
          errors.add('$w 缺少 title');
          continue;
        }
        if (localTitles.contains(et)) {
          errors.add('$w 剧集标题重复：「$et」。同一部内容里剧集标题必须唯一');
          continue;
        }
        localTitles.add(et);
        allEpisodeTitles.add(et);

        final video = (em['video'] ?? em['media'] ?? em['mediaUrl'] ?? '').toString();
        if (video.isEmpty) {
          warnings.add('$w「$et」没有 video 地址');
        }

        eps.add(ManifestEpisode(
          title: et,
          video: video,
          subtitle: (em['subtitle'] ?? em['subtitleUrl'] ?? '').toString(),
          subtitleLang: normalizeSubtitleLang(em['subtitleLang'] ?? em['subtitle_lang']),
          cover: (em['cover'] ?? em['coverUrl'] ?? '').toString(),
          durationSec: int.tryParse('${em['durationSec'] ?? 0}') ?? 0,
        ));
        episodeCount++;
      }
    } else if (rawEps != null) {
      errors.add('$where 的 episodes 必须是数组');
    } else {
      warnings.add('$where「$title」没有 episodes');
    }

    final langRaw = (cm['language'] ?? 'en').toString().trim();

    contents.add(ManifestContent(
      id: id,
      title: title,
      subtitle: (cm['subtitle'] ?? '').toString().trim(),
      type: type,
      language: langRaw.isEmpty ? 'en' : langRaw,
      level: level,
      category: (cm['category'] ?? '').toString().trim(),
      cover: (cm['cover'] ?? cm['coverUrl'] ?? '').toString(),
      episodes: eps,
    ));
  }

  // ---- words ----
  final words = <ManifestWord>[];
  final seenWords = <String>{};

  for (var i = 0; i < wordList.length; i++) {
    final where = 'words[$i]';
    final w = wordList[i];
    if (w is! Map) {
      errors.add('$where 不是对象');
      continue;
    }
    final wm = Map<String, dynamic>.from(w);

    final text = (wm['text'] ?? '').toString().trim();
    if (text.isEmpty) {
      errors.add('$where 缺少 text');
      continue;
    }

    final key = text.toLowerCase();
    if (seenWords.contains(key)) {
      warnings.add('$where「$text」与前面重复，会合并为一条');
    }
    seenWords.add(key);

    final levelRaw = wm['level'];
    int? level;
    if (levelRaw != null) {
      level = normalizeLevel(levelRaw);
      if (level == null) {
        errors.add('$where 的 level 非法：「$levelRaw」');
      }
    }

    final kind = (wm['kind'] ?? '').toString();
    final typeNum = int.tryParse('${wm['type'] ?? ''}');

    words.add(ManifestWord(
      text: text,
      meaning: (wm['meaning'] ?? wm['word_cn'] ?? '').toString().trim(),
      phonetic: (wm['phonetic'] ?? '').toString().trim(),
      level: level,
      cambridge: (wm['cambridge'] ?? '').toString().trim(),
      kind: (kind == 'sentence' || typeNum == 2) ? 'sentence' : 'word',
      image: (wm['image'] ?? wm['imageUrl'] ?? '').toString(),
      audio: (wm['audio'] ?? wm['audioUrl'] ?? '').toString(),
      atSec: int.tryParse('${wm['atSec'] ?? 0}') ?? 0,
    ));
  }

  // ---- schedule ----
  final schedule = <ManifestScheduleItem>[];

  for (var i = 0; i < scheduleList.length; i++) {
    final where = 'schedule[$i]';
    final s = scheduleList[i];
    if (s is! Map) {
      errors.add('$where 不是对象');
      continue;
    }
    final sm = Map<String, dynamic>.from(s);

    final level = normalizeLevel(sm['level']);
    if (level == null) {
      errors.add('$where 的 level 非法');
      continue;
    }

    final day = int.tryParse('${sm['day'] ?? 0}') ?? 0;
    if (day < 1) {
      errors.add('$where 的 day 必须是正整数');
      continue;
    }

    final ep = (sm['episode'] ?? '').toString().trim();
    if (ep.isEmpty) {
      errors.add('$where 缺少 episode');
      continue;
    }
    if (!allEpisodeTitles.contains(ep)) {
      warnings.add('$where 引用了未定义的剧集「$ep」，该条目会被忽略');
    }

    schedule.add(ManifestScheduleItem(
      level: level,
      day: day,
      seq: int.tryParse('${sm['seq'] ?? 1}') ?? 1,
      episode: ep,
      content: (sm['content'] ?? '').toString().trim(),
      // totalMin 是**单集**时长（分钟，可能带小数）；
      // dayTotalMin 是官方给的**当天合计**分钟。
      totalMin: (double.tryParse('${sm['totalMin'] ?? 0}') ?? 0).round(),
    ));
  }

  final ok = errors.isEmpty;
  return ManifestParseResult(
    ok: ok,
    errors: errors,
    warnings: warnings,
    manifest: ok
        ? ParsedManifest(
            name: (map['name'] ?? '导入的资源').toString().trim(),
            baseUrl: baseUrl,
            contents: contents,
            words: words,
            schedule: schedule,
          )
        : null,
    stats: {
      'contents': contents.length,
      'episodes': episodeCount,
      'words': words.length,
      'schedule': schedule.length,
    },
  );
}
