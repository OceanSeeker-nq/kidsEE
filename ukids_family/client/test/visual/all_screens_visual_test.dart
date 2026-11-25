import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/screens/profile_picker_screen.dart';
import 'package:sprout_family/screens/explore_screen.dart';
import 'package:sprout_family/screens/home_screen.dart';
import 'package:sprout_family/screens/me_screen.dart';
import 'package:sprout_family/screens/growth_screen.dart';
import 'package:sprout_family/screens/words_screen.dart';
import 'package:sprout_family/screens/speaking_screen.dart';
import 'package:sprout_family/screens/challenge_dialog.dart';
import 'package:sprout_family/screens/parent_tabs_screens.dart';
import 'package:sprout_family/models.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_state.dart';
import '../support/local_db_test_support.dart';
import '../support/test_harness.dart';

/// 全页面视觉测试：每个页面 × 核心尺寸，不允许溢出/截断。
///
/// 这是本项目最重要的质量闸门：文字超出、遮挡、换行错误都靠这一层抓。

void main() {
  // 单机模式下这些页面都直接读 SQLite，先挂一份带夹具的内存库，
  // 页面才能从「加载中」走到真正的内容态（也才能验到溢出）。
  late Database db;
  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db);
    await seedTestContent(db);
    await seedTestContent(
      db,
      contentId: 'cnt_audio',
      episodeId: 'ep_audio_1',
      type: 'audio',
    );
    await seedTestWords(db, count: 6);
  });
  tearDown(() async {
    await closeTestLocalDb(db);
  });

  final targets = <String, Widget Function()>{
    '选孩子页': () => const ProfilePickerScreen(),
    '今日页': () => const HomeScreen(),
    '探索页': () => const ExploreScreen(),
    '成长页': () => const GrowthScreen(),
    '我的页': () => const MeScreen(),
    '词句库': () => const WordsScreen(),
    '我的录音': () => const SpeakingScreen(),
    '攻略页': () => const ParentGuideScreen(),
  };

  for (final entry in targets.entries) {
    testWidgets('${entry.key} · 多尺寸无溢出', (tester) async {
      for (final screen in Screens.core.entries) {
        // 单机版没有登录页，所有页面都是「已登录」状态。
        // 选孩子页自带 Scaffold，不能再包一层，否则双重 Scaffold 约束异常。
        final selfScaffold = entry.key == '选孩子页';
        final state = loggedInState();
        final collector = await renderAt(
          tester,
          wrapWithScope(state, entry.value(), scaffold: !selfScaffold),
          size: screen.value,
        );
        // 关键：这里用 runAsync 而不是 pump。
        //
        // 单机模式下这些页面会真的查内存 SQLite，而 sqflite_common_ffi 的
        // 查询走真实 async I/O，在 fake_async 的虚拟时钟里永远完不成，
        // 测试会以 “Pending timers” 报错。runAsync 换成真实时钟，
        // 再 pump 一次让 setState 落到帧上。
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        final overflows = collector.overflowErrors;
        if (overflows.isNotEmpty) {
          final msg = overflows.map((e) => e.exceptionAsString()).join('\n---\n');
          fail('[${entry.key} · ${screen.key}] 溢出：\n$msg');
        }
      }
      resetScreen(tester);
    }, timeout: const Timeout(Duration(seconds: 120)));
  }

  testWidgets('晋级挑战弹窗 · 多尺寸无溢出', (tester) async {
    final challenge = LevelChallenge.fromJson({
      'id': 'chal_1',
      'fromLevelId': 5,
      'toLevelId': 6,
      'fromLevelCode': 'P5',
      'toLevelCode': 'P6',
      'status': 'pending',
      'triggerReason': '核心内容已看满 3 遍（100%）',
    });
    for (final screen in Screens.core.entries) {
      resetScreen(tester);
      setScreen(tester, screen.value);
      final collector = ErrorCollector()..install();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AlertDialogQ(challenge: challenge, onDecide: (_) {}),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      } finally {
        collector.restore();
      }
      final overflows = collector.overflowErrors;
      if (overflows.isNotEmpty) {
        fail('[挑战弹窗 · ${screen.key}] 溢出：${overflows.first.exceptionAsString()}');
      }
    }
    resetScreen(tester);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('今日页关键文字不被截断', (tester) async {
    final state = loggedInState();
    await renderAt(tester, wrapWithScope(state, const HomeScreen()), size: Screens.phone);

    // 这些是孩子每天都要看的，截断会直接影响可用性
    for (final text in ['今日', '探索']) {
      expectNotTruncated(tester, text, required: false);
    }
    resetScreen(tester);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
