import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 下载/离线缓存（阶段 2.1 / C2）。
///
/// 家庭网络不稳、出门没网，孩子想看动画就打不开。
/// 这里把「已下载的内容」存到本地，播放时优先读文件。
///
/// 设计取舍：
///   - **不加 SQLite 依赖**。下载条目数量有限（几十条），
///     用 SharedPreferences 存一个 JSON 数组足够，也省一个原生依赖。
///   - **不做断点续传**。家庭网络下单个 episode 通常 10–100MB，
///     重下比实现 Range 续传更简单可靠。失败就让用户重试。
///   - **签名过期自动重取**。媒体 URL 是短时签名的，
///     下载前如果 403 就重新 authorize 拿新链接。
///   - 文件按 episodeId 命名，路径存在 `getApplicationSupportDirectory()/downloads`。
class DownloadService {
  DownloadService._();

  static const String _key = 'downloads_v1';

  /// 内存中的条目表（episodeId → 条目），避免每次读盘。
  static final Map<String, DownloadItem> _items = {};
  static bool _loaded = false;

  /// 进度与状态变化推送
  static final StreamController<List<DownloadItem>> _changes =
      StreamController<List<DownloadItem>>.broadcast();

  static Stream<List<DownloadItem>> get changes => _changes.stream;

  static Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List;
      for (final e in list) {
        final item = DownloadItem.fromJson(Map<String, dynamic>.from(e as Map));
        _items[item.episodeId] = item;
      }
    } catch (_) {
      /* 读坏了就当没有 */
    }
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _items.values.map((e) => e.toJson()).toList();
      await prefs.setString(_key, jsonEncode(list));
    } catch (_) {
      /* 存不上不影响当前会话 */
    }
    _changes.add(all());
  }

  /// 所有条目（按下载时间倒序）。
  static List<DownloadItem> all() {
    final list = _items.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  /// 已下载完成的总大小（字节）。
  static int totalBytes() =>
      _items.values.where((e) => e.status == DownloadStatus.done).fold(0, (s, e) => s + e.sizeBytes);

  /// 查某个 episode 是否已下载完成。
  static Future<String?> localPathFor(String episodeId) async {
    await _ensureLoaded();
    final item = _items[episodeId];
    if (item == null || item.status != DownloadStatus.done) return null;
    if (!await File(item.filePath).exists()) {
      // 文件被系统清了，标成失败让用户重新下
      item.status = DownloadStatus.failed;
      item.error = '文件已丢失';
      await _persist();
      return null;
    }
    return item.filePath;
  }

  static DownloadItem? itemFor(String episodeId) => _items[episodeId];

  /// P2：查本地字幕。离线时播放器优先读它。
  ///
  /// 字幕文件名按 `<episodeId>.<lang>.vtt` 存，lang 为空时用 `default`。
  static Future<String?> localSubtitlePathFor(String episodeId, String lang) async {
    await _ensureLoaded();
    final item = _items[episodeId];
    if (item == null || item.status != DownloadStatus.done) return null;
    final dir = await _dir();
    final key = lang.isEmpty ? 'default' : lang.toLowerCase();
    final candidates = [
      '${dir.path}/${episodeId}.$key.vtt',
      '${dir.path}/${episodeId}.default.vtt',
    ];
    for (final path in candidates) {
      if (await File(path).exists()) return path;
    }
    return null;
  }

  /// P2：把字幕一并下载到本地。失败不影响主媒体下载。
  static Future<void> _saveSubtitle(
    http.Client client,
    String episodeId,
    String url,
    String lang,
  ) async {
    try {
      final res = await client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400 || res.body.isEmpty) return;
      final dir = await _dir();
      final key = lang.isEmpty ? 'default' : lang.toLowerCase();
      await File('${dir.path}/$episodeId.$key.vtt').writeAsString(res.body);
    } catch (_) {
      // 字幕只是锦上添花，失败不报错
    }
  }

  /// 开始下载。
  ///
  /// [resolveUrl] 在 URL 过期时被调用一次，用来重新拿签名链接。
  static Future<void> start({
    required String episodeId,
    required String title,
    required String coverUrl,
    required String initialUrl,
    Future<String?> Function()? resolveUrl,
    String? subtitleUrl,
    String subtitleLang = '',
  }) async {
    await _ensureLoaded();

    final existing = _items[episodeId];
    if (existing != null && existing.status == DownloadStatus.downloading) return;

    final dir = await _dir();
    final ext = _guessExt(initialUrl);
    final filePath = '${dir.path}/$episodeId$ext';

    final item = DownloadItem(
      episodeId: episodeId,
      title: title,
      coverUrl: coverUrl,
      filePath: filePath,
      sizeBytes: 0,
      status: DownloadStatus.downloading,
      progress: 0,
      createdAt: DateTime.now().toIso8601String(),
      subtitleUrl: subtitleUrl,
    );
    _items[episodeId] = item;
    await _persist();

    final client = http.Client();
    try {
      var url = initialUrl;
      var res = await _open(client, url);

      // 403/410 说明签名过期，重新拿一次
      if ((res.statusCode == 403 || res.statusCode == 410) && resolveUrl != null) {
        final fresh = await resolveUrl();
        if (fresh != null && fresh.isNotEmpty) {
          url = fresh;
          res = await _open(client, url);
        }
      }
      if (res.statusCode >= 400) {
        throw Exception('HTTP ${res.statusCode}');
      }

      // B3：以前只在开头设 0、结尾设 1，中间一直是 0，
      // 大文件全程「转圈」看不出进展。现在按 contentLength 分块写盘并实时上报。
      final total = res.contentLength ?? 0;
      final file = File(filePath);
      final sink = file.openWrite();
      var received = 0;
      var lastReported = -1;
      try {
        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final pct = (received / total * 100).floor();
            // 每 2% 才推一次，避免高频 setState
            if (pct != lastReported && pct % 2 == 0) {
              lastReported = pct;
              item.progress = (received / total).clamp(0.0, 1.0);
              item.sizeBytes = received;
              _changes.add(all());
            }
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      final size = await file.length();
      if (size == 0) throw Exception('下载到的文件是空的');

      // P2：字幕随下载一并落地，离线也能看
      final subUrl = subtitleUrl;
      if (subUrl != null && subUrl.isNotEmpty) {
        await _saveSubtitle(client, episodeId, subUrl, subtitleLang);
      }

      item.status = DownloadStatus.done;
      item.progress = 1;
      item.sizeBytes = size;
      item.completedAt = DateTime.now().toIso8601String();
      await _persist();
    } catch (e) {
      item.status = DownloadStatus.failed;
      item.error = e.toString();
      item.progress = 0;
      await _persist();
    } finally {
      client.close();
    }
  }

  /// 发一个 GET 并只拿响应头，供流式写盘用。
  static Future<http.StreamedResponse> _open(http.Client client, String url) async {
    final req = http.Request('GET', Uri.parse(url));
    return client.send(req).timeout(const Duration(seconds: 30));
  }

  static Future<void> remove(String episodeId) async {
    await _ensureLoaded();
    final item = _items.remove(episodeId);
    if (item != null) {
      try {
        final f = File(item.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _persist();
  }

  static Future<void> clearAll() async {
    await _ensureLoaded();
    for (final item in _items.values) {
      try {
        final f = File(item.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _items.clear();
    await _persist();
  }

  static String _guessExt(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final dot = path.lastIndexOf('.');
    if (dot > 0 && path.length - dot <= 6) return path.substring(dot);
    return '.mp4';
  }
}

enum DownloadStatus { downloading, done, failed }

class DownloadItem {
  DownloadItem({
    required this.episodeId,
    required this.title,
    required this.coverUrl,
    required this.filePath,
    required this.sizeBytes,
    required this.status,
    required this.progress,
    required this.createdAt,
    this.completedAt,
    this.error,
    this.subtitleUrl,
  });

  final String episodeId;
  final String title;
  final String coverUrl;
  final String filePath;
  int sizeBytes;
  DownloadStatus status;
  double progress;
  final String createdAt;
  String? completedAt;
  String? error;
  final String? subtitleUrl;

  String get sizeLabel {
    if (sizeBytes <= 0) return '—';
    final mb = sizeBytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)} GB';
    return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  }

  Map<String, dynamic> toJson() => {
        'episodeId': episodeId,
        'title': title,
        'coverUrl': coverUrl,
        'filePath': filePath,
        'sizeBytes': sizeBytes,
        'status': status.name,
        'progress': progress,
        'createdAt': createdAt,
        if (completedAt != null) 'completedAt': completedAt,
        if (error != null) 'error': error,
        if (subtitleUrl != null) 'subtitleUrl': subtitleUrl,
      };

  factory DownloadItem.fromJson(Map<String, dynamic> json) => DownloadItem(
        episodeId: (json['episodeId'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        coverUrl: (json['coverUrl'] ?? '').toString(),
        filePath: (json['filePath'] ?? '').toString(),
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        status: DownloadStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => DownloadStatus.failed,
        ),
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        createdAt: (json['createdAt'] ?? '').toString(),
        completedAt: json['completedAt']?.toString(),
        error: json['error']?.toString(),
        subtitleUrl: json['subtitleUrl']?.toString(),
      );
}
