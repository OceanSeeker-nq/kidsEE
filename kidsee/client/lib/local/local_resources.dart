/// 本地资源库服务（单机版）。
///
/// 这是 [ResourceLibraryScreen] 的数据源，把原来的 6 个 HTTP 接口
/// 换成直接读本地 SQLite。
///
/// 对应的后端接口：
///   GET  /admin/resources/overview      → overview()
///   POST /admin/resources/preview       → preview()
///   POST /admin/resources/import        → import()
///   GET  /admin/resources/sources       → listSources()
///   POST /admin/resources/sources/:id/sync → syncSource()
///   DELETE /admin/resources/sources/:id → deleteSource()
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';
import 'local_importer.dart';
import 'manifest.dart';
import 'resource_package.dart';
import 'resource_validate.dart';

/// 预览结果（对应后端 preview 接口的响应）。
class ResourcePreview {
  const ResourcePreview({
    required this.ok,
    required this.errors,
    required this.warnings,
    required this.stats,
    this.name = '',
    this.baseUrl = '',
  });

  final bool ok;
  final List<String> errors;
  final List<String> warnings;
  final Map<String, int> stats;
  final String name;
  final String baseUrl;
}

class LocalResources {
  LocalResources._(this._db, this._importer);

  final Database _db;
  final LocalImporter _importer;

  static LocalResources? _instance;

  static Future<LocalResources> instance() async {
    if (_instance != null) return _instance!;
    final db = await LocalDb.open();
    _instance = LocalResources._(db.raw, LocalImporter(db.raw));
    return _instance!;
  }

  /// 测试专用：把单例指到外部传入的数据库上；传 null 则清空。
  ///
  /// widget 测试用内存 SQLite，不能走 [LocalDb.open]（要平台插件）。
  /// 加 `@visibleForTesting` 会造成 noise（跨库调用时 lint 不认），
  /// 所以这里只靠名字和方法注释约束：生产代码一律走 [instance]。
  static void resetForTest(Database? db) {
    _instance = db == null ? null : LocalResources._(db, LocalImporter(db));
  }

  /// 测试专用：直接构造一个绑到 [db] 上的实例（不注册为单例）。
  static LocalResources testInstance(Database db) =>
      LocalResources._(db, LocalImporter(db));

  /* ---------------- 概况 ---------------- */

  /// 资源库统计。
  Future<Map<String, int>> overview() async {
    final db = _db;
    Future<int> c(String sql, [List<Object?>? args]) async {
      final rows = await db.rawQuery(sql, args);
      return (rows.first['n'] as int?) ?? 0;
    }

    return {
      'contents': await c("SELECT COUNT(1) AS n FROM contents WHERE status = 'active'"),
      'episodes': await c("SELECT COUNT(1) AS n FROM episodes WHERE status = 'active'"),
      'words': await c("SELECT COUNT(1) AS n FROM words WHERE status = 'active'"),
      'withMedia': await c(
        "SELECT COUNT(1) AS n FROM episodes WHERE status = 'active' AND media_url IS NOT NULL AND media_url <> ''",
      ),
      'withSubtitle': await c('SELECT COUNT(1) AS n FROM episode_subtitles'),
      'sources': await c("SELECT COUNT(1) AS n FROM resource_sources WHERE status = 'active'"),
    };
  }

  /* ---------------- 预览 ---------------- */

  /// 解析 manifest 文本，返回将导入什么、哪些问题。**不写库。**
  ///
  /// [sourceUrl] 是这份清单的地址。清单里没写 `baseUrl` 时，用它推导
  /// 素材根目录（见 [baseUrlFromManifestUrl]），否则相对路径会拼不出来。
  ResourcePreview preview(String text, {String? sourceUrl}) {
    final r = parseManifest(text, manifestUrl: sourceUrl);
    return ResourcePreview(
      ok: r.ok,
      errors: r.errors,
      warnings: r.warnings,
      stats: r.stats,
      name: r.manifest?.name ?? '',
      baseUrl: r.manifest?.baseUrl ?? '',
    );
  }

  /* ---------------- 导入 ---------------- */

  /// 导入 manifest。返回统计。[remember] 为 true 时登记为资源源。
  ///
  /// [sourceUrl] 是清单的地址（从网址导入时传）。两个作用：
  ///   1. 清单没写 `baseUrl` 时用它推导素材根目录；
  ///   2. 记进 `resource_sources.url`，之后点「同步」才拉得到最新清单。
  /// 不记的话源没有地址，同步按钮永远是「这个资源源没有地址」。
  Future<({ImportStats stats, Map<String, Object?>? source})> import(
    String text, {
    String? name,
    bool remember = true,
    String? sourceUrl,
  }) async {
    final r = parseManifest(text, manifestUrl: sourceUrl);
    if (!r.ok || r.manifest == null) {
      throw FormatException('manifest 有误：${r.errors.join('；')}');
    }

    Map<String, Object?>? source;
    if (remember) {
      final url = (sourceUrl ?? '').trim();
      source = await _importer.createSource(
        name: (name ?? r.manifest!.name).trim().isEmpty ? '导入的资源' : (name ?? r.manifest!.name).trim(),
        // 有地址才算「网络源」，否则是家长手动上传的单文件清单。
        kind: url.isEmpty ? 'upload' : 'remote',
        url: url,
        baseUrl: r.manifest!.baseUrl,
      );
    }

    final sourceId = (source?['id'] as String?) ?? 'm';
    final stats = await _importer.import(r.manifest!, sourceId: sourceId);

    if (source != null) {
      await _importer.updateSourceSync(sourceId, stats: stats);
    }

    return (stats: stats, source: source);
  }

  /* ---------------- 离线资源包（.kidsee） ---------------- */

  /// 资源包解压 + 普查，但**不写库**（用于导入前预览）。
  ///
  /// 返回解压结果和普查结果。解压目录会先清空，所以重复预览同一包没问题。
  /// 调方拿到结果后决定是否 [importPackage]（普查对象可复用）。
  Future<({PackageExtractResult extract, ResourceAudit audit})> inspectPackage(
    String zipPath, {
    String? sourceId,
  }) async {
    final dir = await _packageDir(sourceId ?? _tempSourceId());
    final extract = await extractResourcePackage(
      zipPath: zipPath,
      targetDir: dir,
    );
    if (!extract.ok) {
      return (
        extract: extract,
        audit: ResourceAudit(
          name: '导入失败',
          baseUrl: '',
          contents: const <ManifestContent>[],
          words: const <ManifestWord>[],
          schedule: const <ManifestScheduleItem>[],
          rejected: <RejectedItem>[
            for (final e in extract.errors)
              RejectedItem(kind: 'package', label: '资源包', reason: e),
          ],
          missingFiles: const <String>{},
          warnings: extract.warnings,
          totalEpisodes: 0,
          keptEpisodes: 0,
        ),
      );
    }

    // 传 availableFiles → 做完整的「文件存在性」检查。
    final audit = auditManifest(
      extract.manifestText,
      availableFiles: extract.files,
    );
    return (extract: extract, audit: audit);
  }

  /// 把已普查过的资源包导入数据库。
  ///
  /// [extract] / [audit] 来自 [inspectPackage]。写成两步是为了让页面能
  /// 「先预览 → 用户确认 → 再导入」，不用解压两次。
  Future<({ImportStats stats, Map<String, Object?>? source})> importPackage({
    required PackageExtractResult extract,
    required ResourceAudit audit,
    String? name,
  }) async {
    if (!extract.ok) {
      throw FormatException('资源包有问题：${extract.errors.join("；")}');
    }
    if (!audit.ok) {
      throw FormatException('没有可导入的内容：${audit.summary}');
    }

    final source = await _importer.createSource(
      name: (name ?? audit.name).trim().isEmpty ? '离线资源包' : (name ?? audit.name).trim(),
      kind: 'package',
      baseUrl: extract.rootDir,
    );
    final sourceId = source['id'] as String;

    // 把临时解压目录改名为源专属目录，避免两次导入互相覆盖。
    final finalDir = await _packageDir(sourceId);
    final currentDir = extract.rootDir;
    if (p.normalize(currentDir) != p.normalize(finalDir)) {
      // extract.rootDir 可能是 <tmp>/xxx 或 <tmp>/xxx/子文件夹
      // 统一处理：把 tmp 根改名为 sourceId 根，相对结构不变。
      final result = await _relocatePackageDir(
        currentRoot: currentDir,
        extractRoot: extract.rootDir,
        targetRoot: finalDir,
      );
      if (result != null) {
        // 路径变了，重写审计对象里的相对路径基准。
        extract = PackageExtractResult(
          ok: true,
          manifestText: extract.manifestText,
          rootDir: result,
          files: extract.files,
          warnings: extract.warnings,
        );
      }
    }

    final manifest = ParsedManifest(
      name: audit.name,
      baseUrl: '',
      contents: audit.contents,
      words: audit.words,
      schedule: audit.schedule,
    );

    final stats = await _importer.import(
      manifest,
      sourceId: sourceId,
      resourceRoot: extract.rootDir,
    );
    await _importer.updateSourceSync(sourceId, stats: stats);

    return (
      stats: stats,
      source: <String, Object?>{
        ...source,
        'skipped': audit.rejected.length,
        'missing': audit.missingFiles.length,
      },
    );
  }

  /// 删资源包时把解压目录一起删掉（否则素材一直占空间）。
  Future<void> purgePackageDir(String sourceId) async {
    try {
      final dir = Directory(await _packageDir(sourceId));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {
      /* 目录删不掉不影响记录删除 */
    }
  }

  /// 资源包解压根目录：`<appSupport>/media/<sourceId>`。
  Future<String> _packageDir(String sourceId) async {
    final base = await getApplicationSupportDirectory();
    return p.join(base.path, 'media', sourceId);
  }

  String _tempSourceId() =>
      'tmp_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// 把临时目录 rename 成 sourceId 目录，返回新的“资源根”绝对路径。
  ///
  /// 返回 null 表示不需要/没法搬家，调用方保持原路径。
  Future<String?> _relocatePackageDir({
    required String currentRoot,
    required String extractRoot,
    required String targetRoot,
  }) async {
    try {
      // 找到要搬的“顶层包目录”：currentRoot 相对 <appSupport>/media 的那一层。
      final base = await getApplicationSupportDirectory();
      final mediaRoot = p.join(base.path, 'media');
      final rel = p.relative(currentRoot, from: mediaRoot);
      if (rel.startsWith('..')) return null;

      // 顶层目录名 = rel 的第一段
      final segments = rel.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty && s != '.').toList();
      if (segments.isEmpty) return null;
      final topDirName = segments.first;
      final topDir = p.join(mediaRoot, topDirName);

      final targetTop = p.join(mediaRoot, p.basename(targetRoot));
      if (p.normalize(topDir) == p.normalize(targetTop)) return currentRoot;

      if (Directory(targetTop).existsSync()) {
        await Directory(targetTop).delete(recursive: true);
      }
      await Directory(topDir).rename(targetTop);

      // 相对结构不变：原 rootDir - topDir + targetTop
      final rest = p.relative(currentRoot, from: topDir);
      return rest == '.' || rest.isEmpty ? targetTop : p.join(targetTop, rest);
    } catch (_) {
      return null;
    }
  }

  /* ---------------- 资源源 ---------------- */

  Future<List<Map<String, Object?>>> listSources() => _importer.listSources();

  /// 同步某个源：重新从它的 URL 拉 manifest 并导入。
  ///
  /// **先把地址取出来再用**，因为下面 `_importer.import` 会 `replace`
  /// 同 id 的行 —— 顺手清理资源的表里，这个源可能已经被删掉了。
  Future<ImportStats> syncSource(String sourceId) async {
    final rows = await _db.query(
      'resource_sources',
      where: 'id = ?',
      whereArgs: [sourceId],
    );
    if (rows.isEmpty) throw StateError('找不到这个资源源');

    final url = (rows.first['url'] ?? '').toString();
    if (url.isEmpty) {
      throw StateError('这个资源源没有地址，无法同步');
    }

    String text;
    try {
      final res = await _fetchText(url);
      text = res;
    } catch (e) {
      await _importer.updateSourceSync(sourceId, error: '拉取失败：$e');
      rethrow;
    }

    // 带上来源地址：清单可能改成了不写 baseUrl 的写法，靠它反推素材根目录。
    final r = parseManifest(text, manifestUrl: url);
    if (!r.ok || r.manifest == null) {
      final msg = r.errors.join('；');
      await _importer.updateSourceSync(sourceId, error: msg);
      throw FormatException('manifest 有误：$msg');
    }

    final stats = await _importer.import(r.manifest!, sourceId: sourceId);
    await _importer.updateSourceSync(sourceId, stats: stats);
    return stats;
  }

  /// 新增资源源（只登记，不立即同步）。
  Future<Map<String, Object?>> addSource({required String name, String url = ''}) =>
      _importer.createSource(name: name, kind: 'remote', url: url);

  /// 删除资源源。[purge] 为 true 时连内容一起删。
  ///
  /// 如果是离线资源包（`kind == 'package'`），连解压出来的素材目录一起删。
  Future<Map<String, int>?> deleteSource(String sourceId, {bool purge = false}) async {
    Map<String, int>? purged;
    if (purge) {
      purged = await _importer.purgeSource(sourceId);
    }
    await _importer.archiveSource(sourceId);

    // 只有 purge 才删素材；只删“源记录”时保留文件，方便重新登记。
    if (purge) {
      await purgePackageDir(sourceId);
    }
    return purged;
  }

  /* ---------------- 内容查询（孩子端用） ---------------- */

  /// 按阶段查内容。
  Future<List<Map<String, Object?>>> contentsByLevel(int levelId, {String? type}) {
    final where = StringBuffer("status = 'active' AND level_id = ?");
    final args = <Object?>[levelId];
    if (type != null) {
      where.write(' AND type = ?');
      args.add(type);
    }
    return _db.query('contents', where: where.toString(), whereArgs: args, orderBy: 'title');
  }

  /// 查某部内容的所有剧集。
  Future<List<Map<String, Object?>>> episodesOf(String contentId) =>
      _db.query('episodes', where: "content_id = ? AND status = 'active'", whereArgs: [contentId], orderBy: 'sort');

  /// 按阶段查词（用 word_levels 多对多）。
  Future<List<Map<String, Object?>>> wordsByLevel(int levelId, {int limit = 50}) => _db.rawQuery(
        '''
        SELECT w.* FROM words w
        WHERE w.status = 'active'
          AND EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)
        ORDER BY w.text LIMIT ?
        ''',
        [levelId, limit],
      );

  /// 某阶段的排课（第 N 天播哪几集）。
  Future<List<Map<String, Object?>>> scheduleForDay(int levelId, int day) => _db.query(
        'official_schedule',
        where: 'level_id = ? AND day_no = ?',
        whereArgs: [levelId, day],
        orderBy: 'seq',
      );

  /* ---------------- 内部 ---------------- */

  Future<String> _fetchText(String url) async {
    // 单机版仍然支持从 URL 拉 manifest（NAS/网盘）。
    // 只在用户点「同步」时才走网络，平时完全离线。
    final uri = Uri.parse(url);
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw ArgumentError('地址必须是 http(s) 开头');
    }
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw StateError('HTTP ${res.statusCode}');
    }
    return res.body;
  }
}
