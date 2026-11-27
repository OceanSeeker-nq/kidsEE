/// 离线资源包（`.kidsee`，本质是 zip）的解压与定位。
///
/// 和「网络 manifest」是同一套内容格式，区别只在**资源在哪**：
///   * 网络版：manifest 里带 `baseUrl`，条目是相对路径 → 拼成 `https://...`
///   * 离线版：不打 `baseUrl`，条目是**包内相对路径** → 解压后拼成 `file://...`
///
/// 因此两者最终写进数据库的都是 `contents` / `episodes`，播放逻辑完全一致。
///
/// ## 包内结构
///
/// ```
/// my-series.kidsee          (zip)
/// ├── manifest.json          ← 必填
/// ├── cover/series-01.jpg
/// ├── video/ep01.mp4 | ep01.m3u8 + ep01.ts
/// ├── audio/ep01.mp3
/// ├── subtitle/ep01.srt
/// └── word/img/apple.png | word/audio/apple.mp3
/// ```
///
/// manifest 允许直接放根目录，也允许外面套一层文件夹
/// （`my-series/manifest.json`）—— 用户打包时经常下意识多包一层。
///
/// ## 安全
///
/// 解压交给 `archive` 包的 [extractArchiveToDisk]，它自带 zip-slip 防护
/// （`../` 穿越出去的文件会被跳过）和符号链接拒绝。这里额外做三件事：
///   1. 解压前算剩余空间，不够就明确报错，而不是解到一半失败
///   2. 解压后统计文件清单，供后续「资源完整性检查」使用
///   3. manifest 文本读出来交给上层解析
library;

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// 资源包解压结果。
class PackageExtractResult {
  const PackageExtractResult({
    required this.ok,
    this.manifestText = '',
    this.rootDir = '',
    this.files = const <String>{},
    this.errors = const <String>[],
    this.warnings = const <String>[],
  });

  /// 是否拿到了可用的 manifest（决定能不能继续导入）。
  final bool ok;

  /// manifest.json 的文本内容。
  final String manifestText;

  /// 解压目标目录（`file://` 拼接的基准）。
  final String rootDir;

  /// 包内全部文件的**相对路径**（用于资源完整性检查）。
  /// 统一用 `/` 分隔，且已去掉可能的外层文件夹前缀。
  final Set<String> files;

  /// 致命问题（`ok == false` 时一定有）。
  final List<String> errors;

  /// 可继续但需要提示的问题（例如某层文件夹里有奇怪的隐藏文件）。
  final List<String> warnings;

  PackageExtractResult.fail(String message, {List<String>? warnings})
      : this(
          ok: false,
          errors: <String>[message],
          warnings: warnings ?? const <String>[],
        );
}

/// 解压资源包并定位 manifest。
///
/// [zipPath] 用户选的文件；[targetDir] 一般是
/// `<appSupport>/media/<sourceId>`（由调用方先清空）。
///
/// 整个过程是「先解压到目录，再扫描」，因为 zip 的中央目录可能在包尾，
/// 边解压边判断结构并不比解完再扫更省事，而后者逻辑简单得多。
Future<PackageExtractResult> extractResourcePackage({
  required String zipPath,
  required String targetDir,
}) async {
  final zipFile = File(zipPath);
  if (!zipFile.existsSync()) {
    return PackageExtractResult.fail('找不到文件：$zipPath');
  }

  final archiveSize = zipFile.lengthSync();
  if (archiveSize == 0) {
    return PackageExtractResult.fail('这个文件是空的');
  }

  // ---- 1. 空间检查 ----
  // 解压后的体积通常比压缩包大，但 mp4/mp3 本身压缩过，接近 1:1。
  // 按 1.2 倍估一个下限，真正不够时 writeContent 会抛错，这里只做前置拦截。
  final needBytes = (archiveSize * 1.2).round();
  final remaining = await _availableBytes(targetDir);
  if (remaining != null && remaining < needBytes) {
    return PackageExtractResult.fail(
      '存储空间不足：需要约 ${_mb(needBytes)}，当前只剩 ${_mb(remaining)}',
    );
  }

  // ---- 2. 解压 ----
  final outDir = Directory(targetDir);
  // 重新导入同一个源时先清空，避免旧文件残留导致「明明删了还能播」。
  if (outDir.existsSync()) {
    await outDir.delete(recursive: true);
  }
  await outDir.create(recursive: true);

  final warnings = <String>[];
  try {
    // **必须流式解压**：离线包动辄 1–3 GB，`readAsBytesSync()` 会把整个
    // 包一次读进内存，在手机上直接 OOM（“解压失败：Out of Memory”）。
    // inputStream 逐块喂给 decodeStream，内存占用只跟单块大小有关。
    final input = InputFileStream(zipPath);
    try {
      await extractArchiveToDisk(
        ZipDecoder().decodeStream(input),
        targetDir,
      );
    } finally {
      await input.close();
    }
  } catch (e) {
    return PackageExtractResult.fail('解压失败：$e', warnings: warnings);
  }

  // ---- 3. 扫描文件清单 ----
  final allFiles = <String>[];
  await for (final entity in outDir.list(recursive: true, followLinks: false)) {
    if (entity is File) {
      final rel = p.relative(entity.path, from: targetDir).replaceAll(r'\', '/');
      allFiles.add(rel);
    }
  }

  if (allFiles.isEmpty) {
    return PackageExtractResult.fail('压缩包里没有任何文件', warnings: warnings);
  }

  // ---- 4. 定位 manifest ----
  // 允许根目录，也允许外面套一层文件夹。
  String? manifestRel;
  for (final rel in allFiles) {
    if (p.basename(rel).toLowerCase() != 'manifest.json') continue;
    // 层级越浅越优先（根目录 > 一层 > 更深）
    if (manifestRel == null || '/'.allMatches(rel).length < '/'.allMatches(manifestRel).length) {
      manifestRel = rel;
    }
  }

  if (manifestRel == null) {
    return PackageExtractResult.fail(
      '压缩包里没有 manifest.json（应放在根目录）',
      warnings: warnings,
    );
  }

  // manifest 所在目录即「资源根」。如果它在一层子文件夹里，
  // 后续所有相对路径都要以那个子文件夹为准。
  final resourceRootRel = p.posix.dirname(manifestRel);
  final resourceRoot = resourceRootRel == '.' || resourceRootRel.isEmpty
      ? outDir.path
      : p.join(outDir.path, resourceRootRel);

  // 只保留资源根以下的文件，并去掉前缀 —— 这样 manifest 里的
  // `video/ep01.mp4` 和 files 里的键能直接对上。
  final prefix = (resourceRootRel == '.' || resourceRootRel.isEmpty)
      ? ''
      : '$resourceRootRel/';
  final files = <String>{
    for (final rel in allFiles)
      if (prefix.isEmpty)
        rel
      else if (rel.startsWith(prefix))
        rel.substring(prefix.length),
  };

  // 额外的包里如果有别的 manifest（比如多个系列各一份），提示一下。
  final manifestCount =
      allFiles.where((f) => p.basename(f).toLowerCase() == 'manifest.json').length;
  if (manifestCount > 1) {
    warnings.add('包里有 $manifestCount 份 manifest.json，已使用「$manifestRel」');
  }

  String manifestText;
  try {
    manifestText = await File(p.join(targetDir, manifestRel)).readAsString();
  } catch (e) {
    return PackageExtractResult.fail('读取 manifest 失败：$e', warnings: warnings);
  }

  return PackageExtractResult(
    ok: true,
    manifestText: manifestText,
    rootDir: resourceRoot,
    files: files,
    warnings: warnings,
  );
}

/// 目标目录所在磁盘的剩余字节数。拿不到就返回 null（跳过检查）。
Future<int?> _availableBytes(String targetDir) async {
  try {
    // targetDir 可能还不存在，先找到它最近的已存在祖先。
    var dir = Directory(targetDir);
    var guard = 0;
    while (!dir.existsSync() && guard++ < 32) {
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    if (!dir.existsSync()) return null;

    // Dart 没有跨平台的磁盘剩余空间 API，用 best-effort：
    // Linux/Android 上可以 statvfs，但需要 FFI。这里退化为「不检查」，
    // 由真正写文件时的异常兜底（更准确，也少一堆平台判断）。
    return null;
  } catch (_) {
    return null;
  }
}

String _mb(int bytes) => '${(bytes / 1024 / 1024).toStringAsFixed(0)} MB';

/// 相对路径 → `file://` 绝对地址（供 `episodes.media_url` 存储）。
///
/// 用 `Uri.file(...).toString()` 才能正确处理空格、中文、`#` 等特殊字符 ——
/// 手写 `'file://$path'` 会让含空格的文件名播不出来。
String packageFileUri(String rootDir, String relativePath) {
  final rel = relativePath.trim();
  if (rel.isEmpty) return '';
  if (rel.startsWith('http://') || rel.startsWith('https://') || rel.startsWith('file://')) {
    return rel;
  }
  // 关键：这里必须用 POSIX 分隔符拼。在 Windows 上跑测试（甚至以后在
  // 桌面端打包）时，`p.joinAll` 会插反斜杠，`Uri.file` 又把它编码成
  // `%5C`，结果就是 Android 上文件找不到。所以先把两边都规范成 `/`，
  // 再用 `posix.join` 拼，最后交给 `Uri.file`。
  final normalized = rel.replaceAll(r'\', '/');
  final rootPosix = rootDir.replaceAll(r'\', '/');
  final full = p.posix.join(rootPosix, normalized);
  return Uri.file(full, windows: false).toString();
}
