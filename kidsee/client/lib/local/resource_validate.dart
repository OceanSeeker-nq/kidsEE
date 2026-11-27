/// 资源包「最大程度接受」的校验与筛选。
///
/// 原来的 [parseManifest] 是**严格模式**：一条错了整体失败。
/// 但对离线资源包来说这太苛刻 —— 用户从各种渠道拼出来的素材包，
/// 常常有几集缺视频、几张封面没打包、字幕忘放了。
///
/// 如果因为「第 3 集缺个 mp4」就整包拒绝，用户体验很差。
///
/// 这里的策略是**分两级**：
///
/// | 缺什么 | 处理 | 理由 |
/// | --- | --- | --- |
/// | 视频（media） | **丢掉这一集** | 没视频就是不能播，留着只会点了报错 |
/// | 一部内容的剧集全丢光 | **丢掉这部内容** | 空壳内容没意义 |
/// | 字幕 | 保留，只警告 | 没字幕照样能看 |
/// | 封面 | 保留，用占位图 | 同上 |
/// | 词卡图片 / 音频 | 保留，只警告 | 词卡文字是核心，图音是加分 |
/// | 排课条目指向不存在的集 | 丢掉该条 | 与现有 importer 行为一致 |
///
/// 最终返回 [ResourceAudit]：能导的 + 被丢的 + 缺的文件清单，
/// 页面直接拿它渲染「导入完成，跳过 N 集：ep03、ep07…」。
library;

import 'dart:convert';

import 'manifest.dart';

/// 一条被拒绝的条目（内容 / 剧集 / 词）。
class RejectedItem {
  const RejectedItem({
    required this.kind,
    required this.label,
    required this.reason,
  });

  /// `content` / `episode` / `word` / `schedule`
  final String kind;

  /// 人能看懂的名字（标题）。
  final String label;

  /// 为什么丢的。
  final String reason;

  @override
  String toString() => '[$kind] $label：$reason';
}

/// 一次资源普查的结果。
class ResourceAudit {
  ResourceAudit({
    required this.name,
    required this.baseUrl,
    required this.contents,
    required this.words,
    required this.schedule,
    required this.rejected,
    required this.missingFiles,
    required this.warnings,
    required this.totalEpisodes,
    required this.keptEpisodes,
  });

  final String name;
  final String baseUrl;

  /// 通过检查、可以导入的内容（已剔除坏剧集）。
  final List<ManifestContent> contents;
  final List<ManifestWord> words;
  final List<ManifestScheduleItem> schedule;

  final List<RejectedItem> rejected;

  /// manifest 里引用了、但包内/磁盘上找不到的文件（相对路径）。
  final Set<String> missingFiles;

  final List<String> warnings;

  /// manifest 里一共有多少集（含被丢的）。
  final int totalEpisodes;

  /// 检查后留下多少集。
  final int keptEpisodes;

  bool get ok => contents.isNotEmpty || words.isNotEmpty;
  int get droppedEpisodes => totalEpisodes - keptEpisodes;

  /// 给 UI 用的一句话摘要。
  String get summary {
    final parts = <String>[
      '${contents.length} 部内容',
      '$keptEpisodes 集',
      '${words.length} 个词',
    ];
    if (rejected.isNotEmpty) parts.add('跳过 ${rejected.length} 项');
    if (missingFiles.isNotEmpty) parts.add('缺 ${missingFiles.length} 个文件');
    return parts.join(' / ');
  }
}

/// 校验一份 manifest，返回「能导入的部分」。
///
/// [availableFiles] 是资源包里实际存在的文件（相对路径，`/` 分隔）。
/// 传 null 表示**没法检查文件存在性**（网络 manifest / 单文件 JSON），
/// 这时只做结构校验，不做文件存在性检查。
///
/// 就是这一句决定了两条通道共用同一套逻辑：
///   * 离线包 → 传 `files`，做完整检查
///   * 网络 manifest → 传 null，只查结构
ResourceAudit auditManifest(
  String manifestText, {
  Set<String>? availableFiles,
}) {
  final rejected = <RejectedItem>[];
  final missing = <String>{};
  final warnings = <String>[];

  // ---- 1. 先跑一遍严格解析，拿到结构化数据 ----
  //
  // 严格解析会告诉我们「JSON 本身对不对」。如果连 JSON 都坏了，
  // 后面无从下手，直接返回空结果。
  final parsed = parseManifest(manifestText);

  ParsedManifest? manifest = parsed.manifest;
  Map<String, dynamic>? rawMap;

  if (manifest == null) {
    // 严格模式失败不代表没救：可能是某条 content 缺 title 导致整体失败。
    // 尝试放宽 —— 自己解析 JSON，逐条挑能用的。
    try {
      final decoded = jsonDecode(manifestText);
      if (decoded is Map) rawMap = Map<String, dynamic>.from(decoded);
    } catch (e) {
      // JSON 都解析不了，彻底失败。
      return ResourceAudit(
        name: '导入失败',
        baseUrl: '',
        contents: const <ManifestContent>[],
        words: const <ManifestWord>[],
        schedule: const <ManifestScheduleItem>[],
        rejected: <RejectedItem>[
          RejectedItem(kind: 'manifest', label: '整个清单', reason: 'JSON 解析失败：$e'),
        ],
        missingFiles: const <String>{},
        warnings: parsed.warnings,
        totalEpisodes: 0,
        keptEpisodes: 0,
      );
    }

    if (rawMap == null) {
      return ResourceAudit(
        name: '导入失败',
        baseUrl: '',
        contents: const <ManifestContent>[],
        words: const <ManifestWord>[],
        schedule: const <ManifestScheduleItem>[],
        rejected: <RejectedItem>[
          RejectedItem(
            kind: 'manifest',
            label: '整个清单',
            reason: '必须是 JSON 对象',
          ),
        ],
        missingFiles: const <String>{},
        warnings: parsed.warnings,
        totalEpisodes: 0,
        keptEpisodes: 0,
      );
    }

    // 用宽松模式重建。
    warnings.addAll(parsed.errors.map((e) => '已忽略：$e'));
    manifest = _lenientParse(rawMap, rejected, warnings);
  } else {
    warnings.addAll(parsed.warnings);
  }

  if (manifest == null) {
    return ResourceAudit(
      name: '导入失败',
      baseUrl: '',
      contents: const <ManifestContent>[],
      words: const <ManifestWord>[],
      schedule: const <ManifestScheduleItem>[],
      rejected: rejected,
      missingFiles: const <String>{},
      warnings: warnings,
      totalEpisodes: 0,
      keptEpisodes: 0,
    );
  }

  // ---- 2. 逐集检查资源存在性 ----
  var totalEpisodes = 0;
  var keptEpisodes = 0;
  final keptContents = <ManifestContent>[];

  for (final content in manifest.contents) {
    final keptEps = <ManifestEpisode>[];

    for (final ep in content.episodes) {
      totalEpisodes++;

      // 没写视频地址 —— 没得播。
      if (ep.video.trim().isEmpty) {
        rejected.add(RejectedItem(
          kind: 'episode',
          label: '${content.title} · ${ep.title}',
          reason: '没有视频地址',
        ));
        continue;
      }

      // 文件存在性（只在有清单时检查）。
      if (availableFiles != null) {
        final rel = _normalizeRel(ep.video);
        final isHttp = _isHttp(rel);
        if (!isHttp && !availableFiles.contains(rel)) {
          // m3u8 特判：分片可能在同一目录，只要 m3u8 在就行。
          if (!_looksLikeM3u8(rel)) {
            rejected.add(RejectedItem(
              kind: 'episode',
              label: '${content.title} · ${ep.title}',
              reason: '视频文件不在包里：$rel',
            ));
            missing.add(rel);
            continue;
          }
        }
      }

      keptEps.add(ep);
      keptEpisodes++;

      // 附属资源：缺了只警告。
      if (availableFiles != null) {
        _checkOptional(ep.subtitle, availableFiles, missing, '字幕', content.title, ep.title);
        _checkOptional(ep.cover, availableFiles, missing, '封面', content.title, ep.title);
      }
    }

    if (keptEps.isEmpty) {
      if (content.episodes.isNotEmpty) {
        rejected.add(RejectedItem(
          kind: 'content',
          label: content.title,
          reason: '所有剧集都缺视频，整部跳过',
        ));
      }
      continue;
    }

    if (availableFiles != null) {
      _checkOptional(content.cover, availableFiles, missing, '内容封面', content.title, '');
    }

    keptContents.add(ManifestContent(
      id: content.id,
      title: content.title,
      subtitle: content.subtitle,
      type: content.type,
      language: content.language,
      level: content.level,
      category: content.category,
      cover: content.cover,
      episodes: keptEps,
    ));
  }

  // ---- 3. 词的附属资源检查 ----
  for (final w in manifest.words) {
    if (availableFiles == null) break;
    _checkOptional(w.image, availableFiles, missing, '词卡图', w.text, '');
    _checkOptional(w.audio, availableFiles, missing, '词卡音', w.text, '');
  }

  // ---- 4. 排课：指向不存在剧集的条目丢掉 ----
  final keptEpisodeTitles = <String>{
    for (final c in keptContents)
      for (final e in c.episodes) e.title,
  };
  final keptSchedule = <ManifestScheduleItem>[];
  for (final s in manifest.schedule) {
    if (keptEpisodeTitles.contains(s.episode)) {
      keptSchedule.add(s);
    } else {
      rejected.add(RejectedItem(
        kind: 'schedule',
        label: 'P${s.level} 第 ${s.day} 天',
        reason: '引用的剧集「${s.episode}」不存在或已被跳过',
      ));
    }
  }

  if (missing.isNotEmpty) {
    warnings.add('有 ${missing.length} 个文件在清单里被引用但没找到（已降级处理）');
  }

  return ResourceAudit(
    name: manifest.name,
    baseUrl: manifest.baseUrl,
    contents: keptContents,
    words: manifest.words,
    schedule: keptSchedule,
    rejected: rejected,
    missingFiles: missing,
    warnings: warnings,
    totalEpisodes: totalEpisodes,
    keptEpisodes: keptEpisodes,
  );
}

/* ================================================================== */
/* 内部                                                                */
/* ================================================================== */

/// 检查一个「可选资源」是否存在，缺了记进 [missing]。
void _checkOptional(
  String path,
  Set<String> files,
  Set<String> missing,
  String what,
  String owner,
  String sub,
) {
  final rel = _normalizeRel(path);
  if (rel.isEmpty) return; // 没声明就不算缺
  if (_isHttp(rel)) return; // 网络地址不检查
  if (files.contains(rel)) return;
  missing.add(rel);
}

String _normalizeRel(String path) {
  var s = path.trim();
  if (s.isEmpty) return '';
  // 去掉 `./` 前缀
  while (s.startsWith('./')) {
    s = s.substring(2);
  }
  return s.replaceAll(r'\', '/');
}

bool _isHttp(String s) =>
    s.startsWith('http://') || s.startsWith('https://') || s.startsWith('file://');

bool _looksLikeM3u8(String s) => s.toLowerCase().endsWith('.m3u8');

/// 宽松解析：逐条挑能用的，坏的记进 [rejected]。
///
/// 与严格版的关键区别：**绝不因为一条坏数据放弃整份清单**。
ManifestContent? _parseContentLenient(
  dynamic raw,
  int index,
  List<RejectedItem> rejected,
) {
  if (raw is! Map) {
    rejected.add(RejectedItem(
      kind: 'content',
      label: 'contents[$index]',
      reason: '不是对象',
    ));
    return null;
  }
  final m = Map<String, dynamic>.from(raw);
  final title = (m['title'] ?? '').toString().trim();
  if (title.isEmpty) {
    rejected.add(RejectedItem(
      kind: 'content',
      label: 'contents[$index]',
      reason: '缺少 title',
    ));
    return null;
  }

  final type = (m['type'] ?? 'video').toString();
  final eps = <ManifestEpisode>[];
  final rawEps = m['episodes'];
  if (rawEps is List) {
    final seenTitles = <String>{};
    for (var j = 0; j < rawEps.length; j++) {
      final e = rawEps[j];
      if (e is! Map) continue;
      final em = Map<String, dynamic>.from(e);
      final et = (em['title'] ?? '').toString().trim();
      if (et.isEmpty) {
        rejected.add(RejectedItem(
          kind: 'episode',
          label: '$title.episodes[$j]',
          reason: '缺少剧集标题',
        ));
        continue;
      }
      // 同名剧集只保留第一集（严格版这里是硬错误）。
      if (!seenTitles.add(et)) {
        rejected.add(RejectedItem(
          kind: 'episode',
          label: '$title · $et',
          reason: '同一部内容里标题重复',
        ));
        continue;
      }
      eps.add(ManifestEpisode(
        title: et,
        video: (em['video'] ?? em['media'] ?? em['mediaUrl'] ?? '').toString(),
        subtitle: (em['subtitle'] ?? em['subtitleUrl'] ?? '').toString(),
        subtitleLang: normalizeSubtitleLang(em['subtitleLang'] ?? em['subtitle_lang']),
        cover: (em['cover'] ?? em['coverUrl'] ?? '').toString(),
        durationSec: _asInt(em['durationSec'] ?? em['duration']),
      ));
    }
  }

  return ManifestContent(
    id: (m['id'] ?? '').toString().trim().isEmpty
        ? slugOf(title)
        : (m['id'] ?? '').toString().trim(),
    title: title,
    subtitle: (m['subtitle'] ?? '').toString(),
    type: type == 'audio' ? 'audio' : 'video',
    language: (m['language'] ?? 'en').toString(),
    level: normalizeLevel(m['level']),
    category: (m['category'] ?? '').toString(),
    cover: (m['cover'] ?? m['coverUrl'] ?? '').toString(),
    episodes: eps,
  );
}

ParsedManifest? _lenientParse(
  Map<String, dynamic> map,
  List<RejectedItem> rejected,
  List<String> warnings,
) {
  final name = (map['name'] ?? '导入的资源').toString().trim();
  final baseUrl = (map['baseUrl'] ?? '').toString().trim();

  // contents
  final contents = <ManifestContent>[];
  final rawContents = map['contents'];
  if (rawContents is List) {
    for (var i = 0; i < rawContents.length; i++) {
      final c = _parseContentLenient(rawContents[i], i, rejected);
      if (c != null) contents.add(c);
    }
  }

  // words
  final words = <ManifestWord>[];
  final rawWords = map['words'];
  if (rawWords is List) {
    for (final raw in rawWords) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final text = (m['text'] ?? '').toString().trim();
      if (text.isEmpty) {
        rejected.add(const RejectedItem(
          kind: 'word',
          label: '词卡',
          reason: '缺少 text',
        ));
        continue;
      }
      words.add(ManifestWord(
        text: text,
        meaning: (m['meaning'] ?? '').toString(),
        phonetic: (m['phonetic'] ?? '').toString(),
        level: normalizeLevel(m['level']),
        cambridge: (m['cambridge'] ?? '').toString(),
        kind: (m['kind'] ?? 'word').toString(),
        image: (m['image'] ?? '').toString(),
        audio: (m['audio'] ?? '').toString(),
        atSec: _asInt(m['atSec']),
      ));
    }
  }

  // schedule
  final schedule = <ManifestScheduleItem>[];
  final rawSchedule = map['schedule'];
  if (rawSchedule is List) {
    for (final raw in rawSchedule) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final level = normalizeLevel(m['level']);
      final day = _asInt(m['day']);
      final episode = (m['episode'] ?? '').toString().trim();
      if (level == null || day <= 0 || episode.isEmpty) {
        rejected.add(RejectedItem(
          kind: 'schedule',
          label: '排课条目',
          reason: 'level/day/episode 不完整',
        ));
        continue;
      }
      schedule.add(ManifestScheduleItem(
        level: level,
        day: day,
        seq: _asInt(m['seq']) == 0 ? 1 : _asInt(m['seq']),
        episode: episode,
        content: (m['content'] ?? '').toString(),
        totalMin: _asInt(m['totalMin']),
      ));
    }
  }

  if (contents.isEmpty && words.isEmpty) {
    warnings.add('清单里没有可用的内容或词');
  }

  return ParsedManifest(
    name: name,
    baseUrl: baseUrl,
    contents: contents,
    words: words,
    schedule: schedule,
  );
}

int _asInt(dynamic v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse(v.toString()) ?? 0;
}
