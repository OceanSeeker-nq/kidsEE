import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/m3u8.dart';

void main() {
  group('parseM3u8Variants', () {
    test('单码率 media playlist 返回空（无需切换清晰度）', () {
      const text = '''
#EXTM3U
#EXT-X-VERSION:6
#EXT-X-TARGETDURATION:10
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:10.000000,
seg_00000.ts
#EXTINF:10.000000,
seg_00001.ts
#EXT-X-ENDLIST
''';
      expect(parseM3u8Variants(text), isEmpty);
      expect(isMasterPlaylist(text), isFalse);
    });

    test('master playlist 解析出多个码率变体', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
mid/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
high/index.m3u8
''';
      expect(isMasterPlaylist(text), isTrue);
      final variants = parseM3u8Variants(text);
      expect(variants.length, 3);
      expect(variants[0].uri, 'low/index.m3u8');
      expect(variants[0].bandwidthBps, 800000);
      expect(variants[0].width, 640);
      expect(variants[0].height, 360);
      expect(variants[1].qualityLabel, '720P');
      expect(variants[2].qualityLabel, '1080P');
    });

    test('无分辨率时用码率作标签', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1500000
a.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3000000
b.m3u8
''';
      final variants = parseM3u8Variants(text);
      expect(variants.length, 2);
      expect(variants[0].height, 0);
      expect(variants[0].qualityLabel, '1.5Mbps');
      expect(variants[1].qualityLabel, '3.0Mbps');
    });

    test('带引号的 CODECS 属性不干扰解析', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1280000,CODECS="avc1.4d401f,mp4a.40.2",RESOLUTION=1280x720
v720/index.m3u8
''';
      final variants = parseM3u8Variants(text);
      expect(variants.length, 1);
      expect(variants[0].uri, 'v720/index.m3u8');
      expect(variants[0].bandwidthBps, 1280000);
      expect(variants[0].height, 720);
    });

    test('缺失 URI 的变体被跳过', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
mid/index.m3u8
''';
      final variants = parseM3u8Variants(text);
      // 第一条后面紧跟另一条标签（无 URI），应被跳过；只保留第二条。
      expect(variants.length, 1);
      expect(variants[0].uri, 'mid/index.m3u8');
    });

    test('空文本安全', () {
      expect(parseM3u8Variants(''), isEmpty);
      expect(isMasterPlaylist(''), isFalse);
    });
  });
}
