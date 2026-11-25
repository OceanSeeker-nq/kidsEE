import 'package:flutter_test/flutter_test.dart';

import 'fake_state.dart';

void main() {
  test('loggedInState 构造成功', () {
    final state = loggedInState();
    expect(state.isLoggedIn, isTrue);
    expect(state.activeProfile, isNotNull);
    expect(state.activeProfile!.name, '朵朵');
    expect(state.home, isNotNull);
    expect(state.home!.plan.tasks.length, 4);
  });

  test('home 数据含四类任务', () {
    final state = loggedInState();
    final kinds = state.home!.plan.tasks.map((t) => t.taskKind).toList();
    expect(kinds, containsAll(['watch', 'listen', 'word', 'speak']));
  });

  test('额度数据正确', () {
    final state = loggedInState();
    expect(state.home!.quota.video.usedMin, 10);
    expect(state.home!.quota.video.remainingMin, 20);
    expect(state.home!.quota.audio.dailyMin, 20);
  });

  test('单词统计可用', () {
    final state = loggedInState();
    expect(state.home!.wordStats, isNotNull);
    expect(state.home!.wordStats!.due, 2);
  });

  test('levels 有 24 个', () {
    final state = loggedInState();
    expect(state.levels.length, 24);
  });
}
