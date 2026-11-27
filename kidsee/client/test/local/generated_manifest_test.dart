import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/local/manifest.dart';

/// 验证「build_resource.py 生成的 manifest」能否被 App 的解析器接受。
///
/// 只在文件存在时跑（CI / 别的机器没有 E:\video-res 就跳过），
/// 所以不会让正常 `flutter test` 挂掉。
void main() {
  final dir = r'E:\video-res\out';
  final onlineDir = r'E:\video-res\out\online';

  // 在线版：校验 baseUrl 存在且能被解析。
  for (final phase in ['P1', 'P2', 'P3', 'P4']) {
    final file = File('$onlineDir\\$phase.manifest.json');
    test('$phase 在线版 manifest（带 baseUrl）可被解析', () {
      if (!file.existsSync()) return;
      final r = parseManifest(file.readAsStringSync());
      expect(r.ok, isTrue, reason: r.errors.join('; '));
      expect(r.manifest!.baseUrl, startsWith('http'));
    });
  }

  for (final phase in ['P1', 'P2', 'P3', 'P4']) {
    final file = File('$dir\\$phase.manifest.json');
    test('$phase 生成的 manifest 可被 parseManifest 接受', () {
      if (!file.existsSync()) {
        // 没有生成产物就跳过（不算失败）
        return;
      }
      final text = file.readAsStringSync();
      final r = parseManifest(text);
      expect(r.ok, isTrue, reason: '${phase} errors: ${r.errors.join('; ')}');
      final m = r.manifest!;
      expect(m.contents.isNotEmpty, isTrue, reason: '$phase 没有内容');
      expect(m.words.isNotEmpty, isTrue, reason: '$phase 没有词');
      expect(m.schedule.isNotEmpty, isTrue, reason: '$phase 没有排课');

      // 每集都要有 video（hls），字幕填了就必须带 subtitleLang
      for (final c in m.contents) {
        for (final e in c.episodes) {
          expect(e.video.isNotEmpty, isTrue,
              reason: '$phase ${c.id}/${e.title} 缺 video');
          if (e.subtitle.isNotEmpty) {
            expect(e.subtitleLang.isNotEmpty, isTrue,
                reason: '$phase ${e.title} 有字幕但缺 subtitleLang');
          }
        }
      }
      // ignore: avoid_print
      print('[$phase] contents=${m.contents.length} '
          'episodes=${m.contents.fold<int>(0, (s, c) => s + c.episodes.length)} '
          'words=${m.words.length} schedule=${m.schedule.length}');
    });
  }
}
