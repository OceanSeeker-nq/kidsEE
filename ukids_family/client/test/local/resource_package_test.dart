// 离线资源包（.ukids）解压 + 资源普查的单元测试。
//
// 跑的是真实 zip：
//   * 用 archive 包的 ZipFileEncoder 在临时目录里造一个包
//   * 解压到另一个临时目录
//   * 断言 manifest 定位、文件清单、以及「缺视频就丢这一集」的容错策略
//
// 不依赖 SQLite，也不依赖任何平台插件 —— 纯文件系统 + 内存。

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sprout_family/local/resource_package.dart';
import 'package:sprout_family/local/resource_validate.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ukids_pkg_test_');
  });

  tearDown(() async {
    if (tmp.existsSync()) {
      await tmp.delete(recursive: true);
    }
  });

  /// 造一个 zip。`entries` 是 相对路径 → 文本内容。
  Future<String> makeZip(Map<String, String> entries, {String name = 'pkg.ukids'}) async {
    final zipPath = p.join(tmp.path, name);
    final encoder = ZipFileEncoder();
    encoder.create(zipPath);
    for (final e in entries.entries) {
      final bytes = utf8.encode(e.value);
      final archiveFile = ArchiveFile(e.key, bytes.length, bytes);
      encoder.addArchiveFile(archiveFile);
    }
    await encoder.close();
    return zipPath;
  }

  String manifestJson({String? baseUrl, required List<Map<String, Object?>> contents}) {
    return jsonEncode({
      if (baseUrl != null) 'baseUrl': baseUrl,
      'version': 1,
      'name': '测试系列',
      'contents': contents,
    });
  }

  /* ================================================================== */
  /* 解压                                                                */
  /* ================================================================== */

  group('extractResourcePackage', () {
    test('根目录 manifest + 素材 → 文件清单正确', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': '蓝鸟',
            'episodes': [
              {'title': '第1集', 'video': 'video/ep01.mp4'},
            ],
          },
        ]),
        'video/ep01.mp4': 'fake-video-bytes',
        'cover/series.jpg': 'fake-cover',
      });

      final target = p.join(tmp.path, 'out1');
      final r = await extractResourcePackage(zipPath: zip, targetDir: target);

      expect(r.ok, isTrue, reason: r.errors.join('；'));
      expect(r.files, contains('video/ep01.mp4'));
      expect(r.files, contains('cover/series.jpg'));
      expect(r.files, contains('manifest.json'));
      expect(r.manifestText, contains('蓝鸟'));
    });

    test('manifest 在一层子文件夹里也能找到（用户多包了一层）', () async {
      final zip = await makeZip({
        'my-series/manifest.json': manifestJson(contents: [
          {'title': 'A', 'episodes': [{'title': 'e1', 'video': 'v/1.mp4'}]},
        ]),
        'my-series/v/1.mp4': 'x',
      });

      final target = p.join(tmp.path, 'out2');
      final r = await extractResourcePackage(zipPath: zip, targetDir: target);

      expect(r.ok, isTrue, reason: r.errors.join('；'));
      // 文件清单已经剥掉了外层文件夹前缀
      expect(r.files, contains('v/1.mp4'));
      expect(r.files, isNot(contains('my-series/v/1.mp4')));
      // 资源根指向子文件夹
      expect(p.basename(r.rootDir), 'my-series');
    });

    test('没有 manifest.json → 明确报错', () async {
      final zip = await makeZip({'video/1.mp4': 'x'});
      final target = p.join(tmp.path, 'out3');
      final r = await extractResourcePackage(zipPath: zip, targetDir: target);

      expect(r.ok, isFalse);
      expect(r.errors.join(), contains('manifest.json'));
    });

    test('空 zip → 报错', () async {
      final zip = await makeZip({});
      final target = p.join(tmp.path, 'out4');
      final r = await extractResourcePackage(zipPath: zip, targetDir: target);

      expect(r.ok, isFalse);
    });

    test('重复解压到同一目录会先清空旧文件', () async {
      final zip1 = await makeZip({
        'manifest.json': manifestJson(contents: [
          {'title': 'A', 'episodes': [{'title': 'e1', 'video': 'old.mp4'}]},
        ]),
        'old.mp4': 'x',
      }, name: 'a.ukids');
      final target = p.join(tmp.path, 'out5');
      await extractResourcePackage(zipPath: zip1, targetDir: target);

      final zip2 = await makeZip({
        'manifest.json': manifestJson(contents: [
          {'title': 'B', 'episodes': [{'title': 'e1', 'video': 'new.mp4'}]},
        ]),
        'new.mp4': 'y',
      }, name: 'b.ukids');
      final r = await extractResourcePackage(zipPath: zip2, targetDir: target);

      expect(r.files, contains('new.mp4'));
      expect(r.files, isNot(contains('old.mp4')));
    });
  });

  /* ================================================================== */
  /* 普查：最大程度接受                                                    */
  /* ================================================================== */

  group('auditManifest（离线包）', () {
    test('正常包：全部保留', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': '蓝鸟',
            'episodes': [
              {'title': '第1集', 'video': 'video/1.mp4'},
              {'title': '第2集', 'video': 'video/2.mp4'},
            ],
          },
        ]),
        'video/1.mp4': 'x',
        'video/2.mp4': 'y',
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'a'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.ok, isTrue);
      expect(audit.keptEpisodes, 2);
      expect(audit.rejected, isEmpty);
    });

    test('某集缺视频 → 只丢这一集，其余照导', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': '蓝鸟',
            'episodes': [
              {'title': '第1集', 'video': 'video/1.mp4'},
              {'title': '第2集', 'video': 'video/2.mp4'},
              {'title': '第3集', 'video': 'video/3.mp4'},
            ],
          },
        ]),
        'video/1.mp4': 'x',
        // 故意不放 2.mp4
        'video/3.mp4': 'z',
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'b'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.ok, isTrue);
      expect(audit.keptEpisodes, 2);
      expect(audit.droppedEpisodes, 1);
      expect(audit.rejected.any((x) => x.label.contains('第2集')), isTrue);
    });

    test('整部内容都缺视频 → 丢掉这部内容', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': '全缺',
            'episodes': [
              {'title': 'e1', 'video': 'nope/1.mp4'},
              {'title': 'e2', 'video': 'nope/2.mp4'},
            ],
          },
          {
            'title': '正常',
            'episodes': [{'title': 'e1', 'video': 'ok/1.mp4'}],
          },
        ]),
        'ok/1.mp4': 'x',
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'c'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.contents.length, 1);
      expect(audit.contents.first.title, '正常');
      expect(audit.rejected.any((x) => x.kind == 'content' && x.label == '全缺'), isTrue);
    });

    test('缺封面/字幕 → 只警告，内容照导', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': '蓝鸟',
            'cover': 'cover/x.jpg',
            'episodes': [
              {'title': 'e1', 'video': 'v/1.mp4', 'subtitle': 's/1.srt', 'cover': 'c/1.jpg'},
            ],
          },
        ]),
        'v/1.mp4': 'x',
        // 不放封面和字幕
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'd'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.ok, isTrue);
      expect(audit.keptEpisodes, 1);
      expect(audit.missingFiles, contains('cover/x.jpg'));
      expect(audit.missingFiles, contains('s/1.srt'));
      // 没有因为缺附属资源而丢内容
      expect(audit.contents.length, 1);
    });

    test('m3u8 与分片同目录 → 不因为缺分片而丢', () async {
      final zip = await makeZip({
        'manifest.json': manifestJson(contents: [
          {
            'title': 'HLS',
            'episodes': [{'title': 'e1', 'video': 'v/1.m3u8'}],
          },
        ]),
        'v/1.m3u8': '#EXTM3U\nseg001.ts',
        'v/seg001.ts': 'x',
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'e'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.keptEpisodes, 1);
      expect(audit.rejected, isEmpty);
    });

    test('清单 JSON 坏但能解析成对象 → 跳过坏条目继续', () async {
      // episodes 里混了一个非对象和一个缺 title 的
      final text = jsonEncode({
        'version': 1,
        'name': '乱',
        'contents': [
          {
            'title': '好内容',
            'episodes': [
              'not-an-object',
              {'nope': true},
              {'title': 'e1', 'video': 'v/1.mp4'},
            ],
          },
          'not-an-object',
        ],
      });
      final audit = auditManifest(text, availableFiles: {'v/1.mp4'});

      expect(audit.ok, isTrue);
      expect(audit.contents.length, 1);
      expect(audit.keptEpisodes, 1);
      expect(audit.rejected, isNotEmpty);
    });

    test('完全不是 JSON → 明确失败', () {
      final audit = auditManifest('这不是 json {{{');
      expect(audit.ok, isFalse);
      expect(audit.rejected, isNotEmpty);
    });

    test('排课指向被丢弃的剧集 → 该排课条目被丢', () async {
      final zip = await makeZip({
        'manifest.json': jsonEncode({
          'version': 1,
          'name': 'X',
          'contents': [
            {
              'title': '蓝鸟',
              'episodes': [
                {'title': '第1集', 'video': 'v/1.mp4'},
                {'title': '第2集', 'video': 'v/2.mp4'},
              ],
            },
          ],
          'schedule': [
            {'level': 1, 'day': 1, 'episode': '第1集'},
            {'level': 1, 'day': 2, 'episode': '第2集'},
          ],
        }),
        'v/1.mp4': 'x',
        // 2.mp4 缺失
      });
      final r = await extractResourcePackage(
        zipPath: zip,
        targetDir: p.join(tmp.path, 'f'),
      );
      final audit = auditManifest(r.manifestText, availableFiles: r.files);

      expect(audit.keptEpisodes, 1);
      // 只剩指向第1集的排课
      expect(audit.schedule.length, 1);
      expect(audit.schedule.first.episode, '第1集');
    });
  });

  /* ================================================================== */
  /* 网络 manifest：不做文件存在性检查                                      */
  /* ================================================================== */

  group('auditManifest（网络）', () {
    test('传 availableFiles = null → 只查结构，不查文件', () {
      final text = jsonEncode({
        'baseUrl': 'https://nas.local/ukids',
        'version': 1,
        'name': '网络',
        'contents': [
          {
            'title': '蓝鸟',
            'episodes': [
              {'title': 'e1', 'video': 'video/1.mp4'},
              {'title': 'e2', 'video': 'video/2.mp4'},
            ],
          },
        ],
      });
      final audit = auditManifest(text);

      expect(audit.ok, isTrue);
      expect(audit.keptEpisodes, 2);
      expect(audit.missingFiles, isEmpty);
    });

    test('离线包允许 baseUrl 为空（不报错）', () {
      final text = jsonEncode({
        'version': 1,
        'name': '离线',
        'contents': [
          {'title': 'A', 'episodes': [{'title': 'e1', 'video': 'v/1.mp4'}]},
        ],
      });
      final audit = auditManifest(text);
      expect(audit.ok, isTrue);
    });

    test('离线包允许 baseUrl 为 "."', () {
      final text = jsonEncode({
        'baseUrl': '.',
        'version': 1,
        'name': '离线',
        'contents': [
          {'title': 'A', 'episodes': [{'title': 'e1', 'video': 'v/1.mp4'}]},
        ],
      });
      final audit = auditManifest(text);
      expect(audit.keptEpisodes, 1);
    });
  });

  /* ================================================================== */
  /* file:// 地址拼接                                                     */
  /* ================================================================== */

  group('packageFileUri', () {
    test('相对路径 → file:// 绝对地址', () {
      final uri = packageFileUri('/data/app/media/s1', 'video/ep01.mp4');
      expect(uri, startsWith('file://'));
      expect(uri, contains('video/ep01.mp4'));
    });

    test('含空格和中文的文件名被正确编码', () {
      final uri = packageFileUri('/data/app/media/s1', 'video/第 1 集.mp4');
      expect(uri, isNot(contains(' ')));
      expect(Uri.parse(uri).toFilePath(), contains('第 1 集.mp4'));
    });

    test('已是 http/file 地址 → 原样返回', () {
      expect(packageFileUri('/root', 'https://x/y.mp4'), 'https://x/y.mp4');
      expect(packageFileUri('/root', 'file:///a/b.mp4'), 'file:///a/b.mp4');
    });

    test('空路径 → 空串', () {
      expect(packageFileUri('/root', '   '), '');
    });
  });
}
