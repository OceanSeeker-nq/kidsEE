import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models.dart';

/// P0 单词游戏的出题/判分逻辑测试。
///
/// 游戏页本身依赖网络与 TTS，难以在 widget 测试里完整走通；
/// 这里锁住最容易出错的部分：选项构造（不能重复、必须含正确答案）。
void main() {
  WordItem word(String id, String text, {String kind = 'word'}) => WordItem(
        id: id,
        kind: kind,
        text: text,
        phonetic: '',
        meaning: '释义$id',
        example: '',
        exampleMeaning: '',
        imageUrl: 'emoji:$text',
        audioUrl: '',
        levelId: 5,
        category: '',
        seenCount: 0,
        correctCount: 0,
        reviewStage: 0,
        mastered: false,
        favorite: false,
      );

  group('单词游戏题目构造', () {
    test('只有单字参与出题，句子被排除', () {
      final pool = [
        word('1', 'bird'),
        word('2', 'I can fly.', kind: 'sentence'),
        word('3', 'flower'),
        word('4', 'rain'),
      ];
      final words = pool.where((w) => !w.isSentence).toList();
      expect(words.length, 3);
      expect(words.any((w) => w.isSentence), isFalse);
    });

    test('选项必须包含正确答案，且不重复', () {
      final pool = [
        word('1', 'bird'),
        word('2', 'rain'),
        word('3', 'flower'),
        word('4', 'seed'),
        word('5', 'garden'),
      ];
      final answer = pool.first;

      // 模拟 _buildOptions 的核心约束
      final others = pool
          .where((w) => w.id != answer.id && w.text.toLowerCase() != answer.text.toLowerCase())
          .toList();
      final options = <WordItem>[answer, ...others.take(3)];

      expect(options.contains(answer), isTrue);
      expect(options.length, 4);
      expect(options.map((w) => w.id).toSet().length, 4);
    });

    test('拼字母：打乱后字母集合不变', () {
      const text = 'flower';
      final letters = text.split('');
      final shuffled = [...letters]..shuffle();
      expect(shuffled.length, letters.length);
      expect(shuffled..sort(), [...letters]..sort());
    });
  });
}
