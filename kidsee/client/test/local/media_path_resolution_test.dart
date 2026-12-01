import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/local/local_importer.dart';
import 'package:kidsee/local/local_resources.dart';
import 'package:kidsee/local/manifest.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/local_db_test_support.dart';

/// 媒体/字幕/封面的地址解析必须支持**三种来源**。
///
/// 踩过的坑：离线包曾经把 HLS 保留成相对路径（`hls/x/index.m3u8`），
/// 播放器拿到后不知道相对谁，视频/字幕/封面全部加载不到。
///
/// 正确规则：
///
/// | 来源 | manifest 写的 | 入库后 |
/// |---|---|---|
/// | 网络清单 | `hls/x/index.m3u8` | `https://host/path/hls/x/index.m3u8` |
/// | 资源包 | `hls/x/index.m3u8` | `file:///<root>/hls/x/index.m3u8` |
/// | 绝对地址 | `https://cdn/...` | 原样 |
void main() {
  late Database db;

  setUp(() async {
    db = await openTestLocalDb();
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  String p1Manifest() {
    final f = File(
      'C:/Users/whyli/Desktop/ukids/kidsee/testdata/p1remote.json',
    );
    if (!f.existsSync()) fail('缺少测试数据：${f.path}');
    return f.readAsStringSync();
  }

  test('① 网络清单：相对路径 → https 绝对地址', () async {
    final res = LocalResources.testInstance(db);
    await res.import(
      p1Manifest(),
      name: 'net',
      remember: false,
      sourceUrl: 'https://oss.fdsim.com/2021/P1/manifest.json',
    );

    final ep = (await db.query(
      'episodes',
      columns: ['media_url', 'cover_url'],
      limit: 1,
    ))
        .first;
    final sub = (await db.query(
      'episode_subtitles',
      columns: ['url'],
      limit: 1,
    ))
        .first;

    expect(
      ep['media_url'],
      startsWith('https://oss.fdsim.com/2021/P1/hls/'),
      reason: '视频应拼成 https 绝对地址',
    );
    expect(
      ep['cover_url'],
      startsWith('https://oss.fdsim.com/2021/P1/cover/'),
    );
    expect(
      sub['url'],
      startsWith('https://oss.fdsim.com/2021/P1/subtitle/'),
      reason: '字幕必须能拿到完整 URL，否则播放器加载不到',
    );
  });

  test('② 资源包：相对路径 → file:// 绝对地址', () async {
    const root = '/data/user/0/com.kidsee.app/files/packages/p1';
    final parsed = parseManifest(p1Manifest());
    expect(parsed.ok, isTrue, reason: parsed.errors.join('; '));

    await LocalImporter(db).import(parsed.manifest!, resourceRoot: root);

    final ep = (await db.query(
      'episodes',
      columns: ['media_url', 'cover_url'],
      limit: 1,
    ))
        .first;
    final sub = (await db.query(
      'episode_subtitles',
      columns: ['url'],
      limit: 1,
    ))
        .first;

    expect(
      ep['media_url'],
      startsWith('file:///data/user/0/com.kidsee.app/files/packages/p1/hls/'),
      reason: '离线包的视频必须拼成 file:// 绝对路径，不能留相对路径',
    );
    expect(
      ep['cover_url'],
      startsWith('file:///data/user/0/com.kidsee.app/files/packages/p1/cover/'),
    );
    expect(
      sub['url'],
      startsWith(
        'file:///data/user/0/com.kidsee.app/files/packages/p1/subtitle/',
      ),
    );
  });

  test('③ 绝对地址：原样保留，不被拼上 baseUrl', () {
    const json = '''
{
  "version": 1,
  "name": "abs",
  "contents": [{
    "id": "c1", "title": "T", "type": "video", "level": 1,
    "cover": "https://cdn.example.com/c.jpg",
    "episodes": [{
      "title": "E1",
      "video": "https://cdn.example.com/v/index.m3u8",
      "durationSec": 60,
      "subtitle": "https://cdn.example.com/s.srt",
      "cover": "https://cdn.example.com/e.jpg"
    }]
  }]
}
''';
    final r = parseManifest(
      json,
      manifestUrl: 'https://other.host/path/manifest.json',
    );
    expect(r.ok, isTrue, reason: r.errors.join('; '));

    final e = r.manifest!.contents.first.episodes.first;
    expect(e.video, 'https://cdn.example.com/v/index.m3u8');
    expect(e.subtitle, 'https://cdn.example.com/s.srt');
  });

  test('④ 绝对地址 + 离线包：仍然原样保留', () async {
    // 离线包里也可能写绝对地址（比如素材放在 NAS 上）。
    const json = '''
{
  "version": 1,
  "name": "abs-pkg",
  "contents": [{
    "id": "c1", "title": "T", "type": "video", "level": 1,
    "cover": "https://nas.local/c.jpg",
    "episodes": [{
      "title": "E1",
      "video": "https://nas.local/v/index.m3u8",
      "durationSec": 60,
      "subtitle": "https://nas.local/s.srt",
      "cover": "https://nas.local/e.jpg"
    }]
  }]
}
''';
    final parsed = parseManifest(json);
    expect(parsed.ok, isTrue, reason: parsed.errors.join('; '));
    await LocalImporter(db).import(
      parsed.manifest!,
      resourceRoot: '/data/user/0/com.kidsee.app/files/packages/x',
    );

    final ep = (await db.query(
      'episodes',
      columns: ['media_url'],
      limit: 1,
    ))
        .first;
    expect(
      ep['media_url'],
      'https://nas.local/v/index.m3u8',
      reason: '绝对地址不应被离线包根目录覆盖',
    );
  });
}
