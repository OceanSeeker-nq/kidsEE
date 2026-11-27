import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/subtitles.dart';

void main() {
  group('parseSubtitleCues 基础计时', () {
    test('SRT 时间戳逗号毫秒正确解析', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:00,925\n'
          'Dee,\n\n'
          '2\n'
          '00:00:00,925 --> 00:00:02,300\n'
          'where are you?\n';
      final cues = parseSubtitleCues(srt);
      expect(cues.length, 2);
      expect(cues[0].start, Duration.zero);
      expect(cues[0].end, const Duration(milliseconds: 925));
      expect(cues[1].end, const Duration(milliseconds: 2300));
    });

    test('WebVTT 头被忽略', () {
      const vtt = 'WEBVTT\n\n'
          '00:00:01.000 --> 00:00:02.000\n'
          'hello\n';
      final cues = parseSubtitleCues(vtt);
      expect(cues.length, 1);
      expect(cues.first.text, 'hello');
    });

    test('结束早于开始或无效的条目被跳过', () {
      const srt = '1\n'
          '00:00:05,000 --> 00:00:02,000\n'
          'backwards\n\n'
          '2\n'
          '00:00:01,000 --> 00:00:02,000\n'
          'ok\n';
      final cues = parseSubtitleCues(srt);
      expect(cues.length, 1);
      expect(cues.first.text, 'ok');
    });

    test('HTML/ASS 样式标签被剥离', () {
      const srt = '1\n'
          '00:00:01,000 --> 00:00:02,000\n'
          '<i>hi</i> {\\an8}there\n';
      final cues = parseSubtitleCues(srt);
      expect(cues.first.text, 'hi there');
    });
  });

  group('单文件双语混排：按行拆中英', () {
    test('一条 cue 内中文行 + 英文行各自拆出', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:00,925\n'
          '迪迪\n'
          'Dee,\n'
          '\n'
          '2\n'
          '00:00:00,925 --> 00:00:02,300\n'
          '你在哪里\n'
          'where are you?\n';
      final cues = parseSubtitleCues(srt);
      expect(cues.length, 2);
      expect(cues[0].zhText, '迪迪');
      expect(cues[0].enText, 'Dee,');
      expect(cues[0].hasChinese, isTrue);
      expect(cues[0].hasEnglish, isTrue);
      expect(cues[1].zhText, '你在哪里');
      expect(cues[1].enText, 'where are you?');
    });

    test('textFor(zh) 只给中文行，textFor(en) 只给英文行', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          '苹果\n'
          'apple\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.textFor(CueLang.zh), '苹果');
      expect(cue.textFor(CueLang.en), 'apple');
    });

    test('textFor(bilingual) 中英两行拼接', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          '苹果\n'
          'apple\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.textFor(CueLang.bilingual), '苹果\napple');
    });

    test('多行中文 / 多行英文分别用换行连接', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          '第一行中文\n'
          '第二行中文\n'
          'first english\n'
          'second english\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.zhText, '第一行中文\n第二行中文');
      expect(cue.enText, 'first english\nsecond english');
    });
  });

  group('纯单语言字幕的兜底', () {
    test('纯中文字幕：enText 为空，textFor(en) 退回原文', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          '全中文\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.hasChinese, isTrue);
      expect(cue.hasEnglish, isFalse);
      expect(cue.textFor(CueLang.zh), '全中文');
      // 没有英文行时退回原文，避免“英文档”整条消失
      expect(cue.textFor(CueLang.en), '全中文');
    });

    test('纯英文字幕：zhText 为空，textFor(zh) 退回原文', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          'only english here\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.hasChinese, isFalse);
      expect(cue.hasEnglish, isTrue);
      expect(cue.textFor(CueLang.en), 'only english here');
      expect(cue.textFor(CueLang.zh), 'only english here');
    });

    test('数字/标点行判为英文行（非中文）', () {
      const srt = '1\n'
          '00:00:00,000 --> 00:00:01,000\n'
          '1, 2, 3!\n';
      final cue = parseSubtitleCues(srt).first;
      expect(cue.hasChinese, isFalse);
      expect(cue.hasEnglish, isTrue);
    });
  });

  test('空字幕文本返回空列表', () {
    expect(parseSubtitleCues(''), isEmpty);
    expect(parseSubtitleCues('   \n\n  '), isEmpty);
  });
}
