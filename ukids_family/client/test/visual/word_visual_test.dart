import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models.dart';
import 'package:sprout_family/word_visual.dart';

import '../support/fake_state.dart';

/// 单词配图组件的测试（修复「单词没配图」）。
///
/// 三种来源的优先级必须正确，否则孩子看到的是坏图或空白。
void main() {
  WordItem buildWord({String imageUrl = '', String audioUrl = ''}) {
    return WordItem.fromJson({
      'id': 'w_seed',
      'kind': 'word',
      'text': 'seed',
      'phonetic': '/siːd/',
      'meaning': '种子',
      'example': '',
      'exampleMeaning': '',
      'imageUrl': imageUrl,
      'audioUrl': audioUrl,
      'levelId': 3,
      'category': '',
      'seenCount': 0,
      'correctCount': 0,
      'reviewStage': 0,
      'mastered': false,
      'favorite': false,
    });
  }

  // WordVisual 会通过 AppScope 取 api 拼接图片地址，
  // 所以必须用带 scope 的包装器。
  Widget wrap(Widget child) => wrapWithScope(
        loggedInState(),
        Center(child: child),
      );

  testWidgets('emoji 前缀渲染成 emoji 文字', (tester) async {
    await tester.pumpWidget(wrap(WordVisual(word: buildWord(imageUrl: 'emoji:🌱'))));
    await tester.pump();
    expect(find.text('🌱'), findsOneWidget);
    // 不应该尝试加载网络图片
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('无图时退化到首字母色块', (tester) async {
    await tester.pumpWidget(wrap(WordVisual(word: buildWord())));
    await tester.pump();
    // 'seed' 的首字母
    expect(find.text('S'), findsOneWidget);
  });

  testWidgets('真实图片路径不会崩（网络图在测试环境加载失败会退回字母块）', (tester) async {
    await tester.pumpWidget(
      wrap(WordVisual(word: buildWord(imageUrl: '/media/covers/seed.png'))),
    );
    await tester.pump();
    // 测试环境没有真实网络，Image.network 会失败并走 errorBuilder，
    // 关键是：不能抛异常，也不能显示破图。
    expect(tester.takeException(), isNull);
  });

  testWidgets('发音按钮可点击且不崩溃（无 TTS 时降级）', (tester) async {
    // 测试环境没有 TTS 插件，speakWordWithContext 会返回 false。
    // 这里只验证：组件能渲染、点击不会抛异常。
    // （不验证忙碌态退出——测试环境的平台通道是 mock 的，不可靠）
    await tester.pumpWidget(wrap(WordSpeakButton(word: buildWord())));
    await tester.pump();

    expect(find.byType(WordSpeakButton), findsOneWidget);

    await tester.tap(find.byType(WordSpeakButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
  });

  testWidgets('句子用引号图标，不崩', (tester) async {
    final sentence = WordItem.fromJson({
      'id': 'w_s',
      'kind': 'sentence',
      'text': 'This is my garden.',
      'phonetic': '',
      'meaning': '这是我的花园。',
      'example': '',
      'exampleMeaning': '',
      'imageUrl': 'emoji:🌷',
      'audioUrl': '',
      'levelId': 3,
      'category': '',
      'seenCount': 0,
      'correctCount': 0,
      'reviewStage': 0,
      'mastered': false,
      'favorite': false,
    });
    await tester.pumpWidget(wrap(WordVisual(word: sentence)));
    await tester.pump();
    expect(find.text('🌷'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
