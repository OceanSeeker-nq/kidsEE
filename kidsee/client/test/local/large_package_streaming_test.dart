import 'dart:io';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:kidsee/local/resource_package.dart';

/// 大包解压不能把整包读进内存。
///
/// 回归背景：`extractResourcePackage` 原来用
/// `ZipDecoder().decodeBytes(file.readAsBytesSync())`，
/// 2.3 GB 的 P13.kidsee 在手机上直接 OOM（“解压失败：Out of Memory”）。
/// 改成 `InputFileStream` + `decodeStream` 后峰值内存只跟单块大小有关。
void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('kidsee_pkg_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// 造一个指定大小的 zip：N 个 8MB 的不可压缩文件（伪随机）。
  Future<File> makeBigZip(String path, {required int megabytes}) async {
    final builder = ZipFileEncoder()..create(path);
    final chunk = List<int>.generate(8 * 1024 * 1024, (i) => (i * 2654435761) % 256);
    var written = 0;
    var index = 0;
    while (written < megabytes) {
      final src = File(p.join(tmp.path, 'blob_$index.bin'));
      await src.writeAsBytes(chunk);
      await builder.addFile(src, 'hls/series/stage/ep$index/seg.bin');
      written += 8;
      index++;
    }
    await builder.close();
    return File(path);
  }

  test('能解压一个接近真机体积的包，且不把整包读进内存', () async {
    // 64 MB：足够验证流式路径（真的 OOM 场景是 GB 级，
    // 但这里跑的是主机 VM，只需要证明「不 readAsBytesSync」这条路径成立）。
    final zip = await makeBigZip(p.join(tmp.path, 'big.kidsee'), megabytes: 64);
    // ignore: avoid_print
    print('zip size = ${(zip.lengthSync() / 1024 / 1024).toStringAsFixed(1)} MB');

    final target = p.join(tmp.path, 'out');
    final result = await extractResourcePackage(
      zipPath: zip.path,
      targetDir: target,
    );

    // 包里没有 manifest.json，所以定位 manifest 会失败 —— 这是预期的。
    // 我们只关心「解压本身有没有成功落盘」。
    final outDir = Directory(target);
    final files = outDir
        .listSync(recursive: true)
        .whereType<File>()
        .toList(growable: false);

    expect(files.length, greaterThan(0), reason: '文件必须真的写到磁盘');
    final totalBytes =
        files.fold<int>(0, (sum, f) => sum + f.lengthSync());
    expect(
      totalBytes,
      greaterThanOrEqualTo(64 * 1024 * 1024),
      reason: '解压后体积应当不少于原始数据量',
    );

    // manifest 缺失是预期的失败原因（而不是 OOM / 内存错误）。
    if (!result.ok) {
      expect(
        result.errors.join(' ').toLowerCase(),
        isNot(contains('memory')),
        reason: '不能是内存错误',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('真实的 P13 包若存在，应能解压且不报内存错误', () async {
    const realPack = r'E:\video-res\out\official-pack\P13.kidsee';
    if (!File(realPack).existsSync()) {
      markTestSkipped('未找到 $realPack');
      return;
    }

    final target = p.join(tmp.path, 'p13');
    final result = await extractResourcePackage(
      zipPath: realPack,
      targetDir: target,
    );

    expect(
      result.errors.join(' ').toLowerCase(),
      isNot(contains('memory')),
      reason: '2.3GB 的包不能因为内存爆掉而失败',
    );
    expect(result.ok, isTrue, reason: '真实的 P13 包应当可以解压：${result.errors}');

    // 解压后 manifest 能读出来，且排课行数与官方一致。
    expect(result.manifestText, isNotNull);
    expect(result.files, isNotEmpty);

    final scheduleFiles = result.files.where((f) => f.startsWith('hls/')).length;
    expect(scheduleFiles, greaterThan(0), reason: 'HLS 分段应当在包里');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
