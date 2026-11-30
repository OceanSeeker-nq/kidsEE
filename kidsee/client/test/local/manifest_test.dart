import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/local/manifest.dart';

/// manifest 解析与校验测试。
///
/// 这些断言与后端 `check-resources.mjs` 保持一致——单机化后规则不能变。
void main() {
  group('resolveUrl', () {
    test('空路径返回空', () {
      expect(resolveUrl('https://nas.local/kidsee/', ''), '');
    });

    test('完整 URL 原样返回', () {
      expect(
        resolveUrl('https://nas.local/', 'https://cdn.com/a.mp4'),
        'https://cdn.com/a.mp4',
      );
    });

    test('相对路径拼 baseUrl（带尾斜杠）', () {
      expect(
        resolveUrl('https://nas.local/kidsee/', 'videos/a.mp4'),
        'https://nas.local/kidsee/videos/a.mp4',
      );
    });

    test('相对路径拼 baseUrl（不带尾斜杠）', () {
      expect(
        resolveUrl('https://nas.local/kidsee', 'videos/a.mp4'),
        'https://nas.local/kidsee/videos/a.mp4',
      );
    });

    test('以 / 开头取 origin', () {
      expect(
        resolveUrl('https://nas.local:8000/kidsee/', '/media/a.mp4'),
        'https://nas.local:8000/media/a.mp4',
      );
    });

    test('没有 baseUrl 时原样返回', () {
      expect(resolveUrl('', 'videos/a.mp4'), 'videos/a.mp4');
    });
  });

  group('normalizeLevel', () {
    test('接受数字', () {
      expect(normalizeLevel(1), 1);
      expect(normalizeLevel(24), 24);
    });

    test('接受字符串数字', () {
      expect(normalizeLevel('5'), 5);
    });

    test('接受 P 前缀', () {
      expect(normalizeLevel('P1'), 1);
      expect(normalizeLevel('p24'), 24);
    });

    test('越界返回 null', () {
      expect(normalizeLevel(0), isNull);
      expect(normalizeLevel(25), isNull);
      expect(normalizeLevel('P99'), isNull);
    });

    test('非数字返回 null', () {
      expect(normalizeLevel('abc'), isNull);
      expect(normalizeLevel(null), isNull);
    });
  });

  group('parseManifest — 基础', () {
    test('空文本被拒', () {
      final r = parseManifest('');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('空'));
    });

    test('非法 JSON 被拒', () {
      final r = parseManifest('{not json}');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('JSON'));
    });

    test('数组不是合法 manifest', () {
      final r = parseManifest('[]');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('对象'));
    });

    test('版本号必须是 1', () {
      final r = parseManifest('{"version": 2, "contents": []}');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('version'));
    });

    test('baseUrl 必须是 http(s)', () {
      final r = parseManifest('{"baseUrl": "ftp://x/"}');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('http'));
    });

    test('完全空的 manifest 能解析但给警告', () {
      final r = parseManifest('{"version": 1}');
      expect(r.ok, isTrue);
      expect(r.warnings.any((w) => w.contains('既没有')), isTrue);
    });
  });

  group('parseManifest — contents', () {
    test('缺 title 被拒', () {
      final r = parseManifest('{"contents": [{"id": "a"}]}');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('title'));
    });

    test('id 重复被拒', () {
      final r = parseManifest('''
        {"contents": [
          {"id": "same", "title": "A"},
          {"id": "same", "title": "B"}
        ]}
      ''');
      expect(r.ok, isFalse);
      expect(r.errors.any((e) => e.contains('重复')), isTrue);
    });

    test('非法 level 被拒', () {
      final r = parseManifest('{"contents": [{"title": "A", "level": 99}]}');
      expect(r.ok, isFalse);
      expect(r.errors.any((e) => e.contains('level')), isTrue);
    });

    test('非法 type 被拒', () {
      final r = parseManifest('{"contents": [{"title": "A", "type": "image"}]}');
      expect(r.ok, isFalse);
      expect(r.errors.any((e) => e.contains('type')), isTrue);
    });

    test('同一 content 内剧集重名被拒', () {
      final r = parseManifest('''
        {"contents": [
          {"title": "A", "episodes": [
            {"title": "Same", "video": "a.mp4"},
            {"title": "Same", "video": "b.mp4"}
          ]}
        ]}
      ''');
      expect(r.ok, isFalse);
      expect(r.errors.any((e) => e.contains('剧集标题重复')), isTrue);
    });

    test('不同 content 之间允许同名剧集', () {
      final r = parseManifest('''
        {"contents": [
          {"id": "c1", "title": "P1 部分", "level": 1, "episodes": [
            {"title": "Baby Shark", "video": "a.mp4"}
          ]},
          {"id": "c2", "title": "P2 部分", "level": 2, "episodes": [
            {"title": "Baby Shark", "video": "a.mp4"}
          ]}
        ]}
      ''');
      expect(r.ok, isTrue, reason: r.errors.join('; '));
      expect(r.stats['contents'], 2);
      expect(r.stats['episodes'], 2);
    });

    test('level 接受 P 前缀', () {
      final r = parseManifest('{"contents": [{"title": "A", "level": "P4"}]}');
      expect(r.ok, isTrue);
      expect(r.manifest!.contents.first.level, 4);
    });
  });

  group('parseManifest — words', () {
    test('缺 text 被拒', () {
      final r = parseManifest('{"words": [{"meaning": "四"}]}');
      expect(r.ok, isFalse);
      expect(r.errors.first, contains('text'));
    });

    test('重复词只警告不报错', () {
      final r = parseManifest('''
        {"words": [
          {"text": "four", "level": 1},
          {"text": "Four", "level": 2}
        ]}
      ''');
      expect(r.ok, isTrue);
      expect(r.warnings.any((w) => w.contains('重复')), isTrue);
    });

    test('type=2 识别为句子', () {
      final r = parseManifest('{"words": [{"text": "I can fly.", "type": 2}]}');
      expect(r.ok, isTrue);
      expect(r.manifest!.words.first.kind, 'sentence');
    });
  });

  group('parseManifest — schedule', () {
    test('引用不存在的剧集只警告', () {
      final r = parseManifest('''
        {"contents": [{"title": "A", "episodes": [{"title": "E1", "video": "a.mp4"}]}],
         "schedule": [{"level": 1, "day": 1, "episode": "不存在"}]}
      ''');
      expect(r.ok, isTrue);
      expect(r.warnings.any((w) => w.contains('未定义')), isTrue);
    });

    test('day 必须是正整数', () {
      final r = parseManifest('''
        {"contents": [{"title": "A", "episodes": [{"title": "E1", "video": "a.mp4"}]}],
         "schedule": [{"level": 1, "day": 0, "episode": "E1"}]}
      ''');
      expect(r.ok, isFalse);
      expect(r.errors.any((e) => e.contains('day')), isTrue);
    });

    test('同一集可在多个阶段排课', () {
      final r = parseManifest('''
        {"contents": [{"id": "c1", "title": "A", "episodes": [{"title": "E1", "video": "a.mp4"}]}],
         "schedule": [
           {"level": 1, "day": 1, "episode": "E1"},
           {"level": 2, "day": 1, "episode": "E1", "content": "c1"}
         ]}
      ''');
      expect(r.ok, isTrue);
      expect(r.stats['schedule'], 2);
    });
  });

  group('parseManifest — 完整示例', () {
    test('标准 manifest 能正确解析', () {
      final r = parseManifest('''
      {
        "version": 1,
        "name": "我家的资源库",
        "baseUrl": "https://nas.local/kidsee/",
        "contents": [
          {
            "id": "sss-s1",
            "title": "Super Simple Songs",
            "subtitle": "第1阶",
            "type": "video",
            "language": "en",
            "level": 1,
            "cover": "covers/sss-s1.jpg",
            "episodes": [
              {"title": "Baby Shark", "video": "videos/babyshark.mp4", "subtitle": "subs/babyshark.srt"}
            ]
          }
        ],
        "words": [
          {"text": "four", "meaning": "四", "level": 1, "image": "words/four.png", "audio": "words/four.mp3"}
        ],
        "schedule": [
          {"level": 1, "day": 1, "seq": 1, "episode": "Baby Shark"}
        ]
      }
      ''');
      expect(r.ok, isTrue, reason: r.errors.join('; '));
      expect(r.stats['contents'], 1);
      expect(r.stats['episodes'], 1);
      expect(r.stats['words'], 1);
      expect(r.stats['schedule'], 1);

      final m = r.manifest!;
      expect(m.name, '我家的资源库');
      expect(m.baseUrl, 'https://nas.local/kidsee/');
      expect(m.contents.first.episodes.first.subtitle, 'subs/babyshark.srt');
      expect(m.words.first.meaning, '四');
    });
  });

  group('baseUrl 自动推导', () {
    test('从 manifest 地址取目录', () {
      expect(
        baseUrlFromManifestUrl('https://oss.example.cn/2021/P1/manifest.json'),
        'https://oss.example.cn/2021/P1',
      );
      expect(
        baseUrlFromManifestUrl('https://host/a/b/c.json?v=1'),
        'https://host/a/b',
      );
    });

    test('根目录 / 非 http 地址返回空串', () {
      expect(baseUrlFromManifestUrl('https://host/manifest.json'), '');
      expect(baseUrlFromManifestUrl(''), '');
      expect(baseUrlFromManifestUrl(null), '');
      expect(baseUrlFromManifestUrl('file:///sdcard/manifest.json'), '');
      expect(baseUrlFromManifestUrl('not a url'), '');
    });

    test('显式 baseUrl 优先于推导', () {
      expect(
        effectiveBaseUrl('https://cdn.example.cn/root/',
            manifestUrl: 'https://oss.example.cn/2021/P1/manifest.json'),
        'https://cdn.example.cn/root/',
      );
      expect(
        effectiveBaseUrl('', manifestUrl: 'https://oss.example.cn/2021/P1/manifest.json'),
        'https://oss.example.cn/2021/P1',
      );
      // 离线包的 `.` / 空串不能被网络地址覆盖（这个场景下也没传 url）。
      expect(effectiveBaseUrl('.'), '');
    });

    test('清单不写 baseUrl 时用清单地址推导', () {
      // 这份清单和线上 P1 资源的结构一致：没有 baseUrl，
      // video / cover / subtitle 全是相对清单目录的路径。
      final r = parseManifest('''
        {
          "version": 1,
          "name": "P1 课程",
          "contents": [{
            "id": "sss-01",
            "title": "Super Simple Songs",
            "level": 1,
            "cover": "cover/super-simple-songs/stage-01/10-little-bicycles.jpg",
            "episodes": [{
              "title": "10 Little Bicycles",
              "video": "hls/super-simple-songs/stage-01/10-little-bicycles/index.m3u8",
              "subtitle": "subtitle/super-simple-songs/stage-01/10-little-bicycles.srt",
              "durationSec": 122
            }]
          }]
        }
        ''', manifestUrl: 'https://oss.example.cn/2021/P1/manifest.json');
      expect(r.ok, isTrue, reason: r.errors.join('; '));
      expect(r.manifest!.baseUrl, 'https://oss.example.cn/2021/P1');
      // 关键：相对路径此时能拼出可直接播的绝对地址。
      expect(
        resolveUrl(r.manifest!.baseUrl, r.manifest!.contents.first.episodes.first.video),
        'https://oss.example.cn/2021/P1/hls/super-simple-songs/stage-01/10-little-bicycles/index.m3u8',
      );
    });

    test('不传 manifestUrl 时行为与以前一致（baseUrl 为空）', () {
      final r = parseManifest('{"contents": [{"title": "A"}]}');
      expect(r.ok, isTrue);
      expect(r.manifest!.baseUrl, '');
    });
  });

  group('looksLikeHlsPath', () {
    test('识别 m3u8', () {
      expect(looksLikeHlsPath('hls/a/index.m3u8'), isTrue);
      expect(looksLikeHlsPath('https://x/y/index.m3u8?t=1'), isTrue);
      expect(looksLikeHlsPath('hls/a/index'), isTrue);
      expect(looksLikeHlsPath('hls/a/'), isTrue);
    });

    test('非 HLS 不误判', () {
      expect(looksLikeHlsPath('videos/a.mp4'), isFalse);
      expect(looksLikeHlsPath('audio/a.mp3'), isFalse);
      expect(looksLikeHlsPath(''), isFalse);
    });
  });

  group('normalizeSubtitleLang', () {
    test('识别常见写法', () {
      expect(normalizeSubtitleLang('bilingual'), 'bilingual');
      expect(normalizeSubtitleLang('中英'), 'bilingual');
      expect(normalizeSubtitleLang('双语'), 'bilingual');
      expect(normalizeSubtitleLang('zh'), 'zh');
      expect(normalizeSubtitleLang('中'), 'zh');
      expect(normalizeSubtitleLang('中文'), 'zh');
      expect(normalizeSubtitleLang('EN'), 'en');
      expect(normalizeSubtitleLang('英文'), 'en');
    });

    test('空 / 非法返回空串', () {
      expect(normalizeSubtitleLang(null), '');
      expect(normalizeSubtitleLang(''), '');
      expect(normalizeSubtitleLang('fr'), '');
    });
  });

  group('episodes[].subtitleLang 解析', () {
    test('显式 subtitleLang 被读入并归一', () {
      final r = parseManifest('''
      {"contents": [{"title": "A", "episodes": [
        {"title": "E1", "video": "a.m3u8", "subtitle": "a.srt", "subtitleLang": "中英"}
      ]}]}
      ''');
      expect(r.ok, isTrue, reason: r.errors.join('; '));
      expect(r.manifest!.contents.first.episodes.first.subtitleLang, 'bilingual');
    });

    test('不写 subtitleLang 时为空串（导入时回退 en）', () {
      final r = parseManifest('''
      {"contents": [{"title": "A", "episodes": [
        {"title": "E1", "video": "a.m3u8", "subtitle": "a.srt"}
      ]}]}
      ''');
      expect(r.ok, isTrue);
      expect(r.manifest!.contents.first.episodes.first.subtitleLang, '');
    });
  });
}
