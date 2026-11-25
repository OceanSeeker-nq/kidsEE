import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/playback_error.dart';

/// 播放失败分类测试（阶段 2.4）。
///
/// 重点：各类异常能被正确归类，且每类都有人话文案与可操作建议。
void main() {
  PlaybackError parse(String message) => PlaybackError.from(Exception(message));

  group('网络类', () {
    test('SocketException → network', () {
      final e = parse('SocketException: Failed host lookup');
      expect(e.kind, PlaybackErrorKind.network);
      expect(e.retryable, isTrue);
    });
    test('Connection refused → network', () {
      expect(parse('connection refused').kind, PlaybackErrorKind.network);
    });
    test('Timeout → network', () {
      expect(parse('Operation timed out').kind, PlaybackErrorKind.network);
    });
    test('网络类值得换线路', () {
      expect(parse('SocketException').shouldTryAnotherLine, isTrue);
    });
  });

  group('资源不存在', () {
    test('404 → notFound', () {
      final e = parse('HTTP 404 Not Found');
      expect(e.kind, PlaybackErrorKind.notFound);
      expect(e.retryable, isFalse);
    });
    test('中文「找不到」也能识别', () {
      expect(parse('没有找到这一集').kind, PlaybackErrorKind.notFound);
    });
  });

  group('格式问题', () {
    test('codec → format', () {
      final e = parse('Unsupported codec: hevc');
      expect(e.kind, PlaybackErrorKind.format);
      expect(e.retryable, isFalse);
    });
    test('format 关键词', () {
      expect(parse('Invalid format').kind, PlaybackErrorKind.format);
    });
  });

  group('额度与并发', () {
    test('quota → quota', () {
      final e = parse('QUOTA_EXHAUSTED');
      expect(e.kind, PlaybackErrorKind.quota);
      expect(e.retryable, isFalse);
    });
    test('locked → quota', () {
      expect(parse('session locked').kind, PlaybackErrorKind.quota);
    });
    test('concurrent → concurrency', () {
      final e = parse('TOO_MANY_CONCURRENT');
      expect(e.kind, PlaybackErrorKind.concurrency);
      expect(e.retryable, isTrue);
    });
  });

  group('鉴权', () {
    test('401 → auth', () {
      final e = parse('HTTP 401 Unauthorized');
      expect(e.kind, PlaybackErrorKind.auth);
      expect(e.retryable, isFalse);
    });
    test('token 过期', () {
      expect(parse('token expired').kind, PlaybackErrorKind.auth);
    });
  });

  group('未知错误', () {
    test('乱七八糟的错误归为 unknown', () {
      final e = parse('something weird happened');
      expect(e.kind, PlaybackErrorKind.unknown);
      expect(e.retryable, isTrue);
    });
  });

  group('文案质量', () {
    test('每个分类都有标题与说明', () {
      final samples = [
        'SocketException',
        '404',
        'codec error',
        'QUOTA_EXHAUSTED',
        'TOO_MANY_CONCURRENT',
        '401',
        'unknown',
      ];
      for (final s in samples) {
        final e = parse(s);
        expect(e.title, isNotEmpty, reason: '$s 缺标题');
        expect(e.message, isNotEmpty, reason: '$s 缺说明');
        // 不能直接暴露技术术语给家长
        expect(
          e.message.contains('Exception'),
          isFalse,
          reason: '$s 的说明里出现了技术术语',
        );
      }
    });

    test('每类都有可操作按钮文案', () {
      final kinds = [
        'SocketException',
        '404',
        'codec',
        'QUOTA_EXHAUSTED',
        'TOO_MANY_CONCURRENT',
        '401',
        'mystery',
      ];
      for (final k in kinds) {
        expect(parse(k).action, isNotNull, reason: '$k 缺按钮文案');
      }
    });
  });
}
