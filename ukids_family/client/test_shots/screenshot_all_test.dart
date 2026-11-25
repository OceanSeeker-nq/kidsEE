import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/screens/profile_picker_screen.dart';
import 'package:sprout_family/screens/explore_screen.dart';
import 'package:sprout_family/screens/growth_screen.dart';
import 'package:sprout_family/screens/home_screen.dart';
import 'package:sprout_family/screens/me_screen.dart';
import 'package:sprout_family/screens/speaking_screen.dart';
import 'package:sprout_family/screens/words_screen.dart';
import 'package:sprout_family/screens/parent_tabs_screens.dart';
import 'package:sprout_family/screens/challenge_dialog.dart';
import 'package:sprout_family/models.dart';

import '../test/support/fake_state.dart';
import '../test/support/font_loader.dart';

// 截图采集：把每个页面在多个尺寸下渲染成 PNG。
// 产物目录：docs/screenshots/widget/
// 用 `flutter test test/screenshots --update-goldens` 刷新。
// 日常回归不跑（由 dart_test.yaml 排除）。
void main() {
  // 截图采集单独跑，不进常规回归：
  // 每次 UI 改动都会让 golden 不匹配，日常测试里跑没有意义。
  // 需要生成/刷新截图时用：flutter test test/screenshots --update-goldens
  // （靠目录隔离，不靠开关）

  // golden 的相对路径是相对 test 文件自身，用绝对路径避开嵌套问题
  final outDir = Directory(
    'C:/Users/whyli/Desktop/ukids/ukids_family/docs/screenshots/widget',
  );
  setUpAll(() async {
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    await loadTestFonts();
  });

  final pages = <String, Widget Function()>{
    'picker': () => const ProfilePickerScreen(),
    'home': () => const HomeScreen(),
    'explore': () => const ExploreScreen(),
    'growth': () => const GrowthScreen(),
    'me': () => const MeScreen(),
    'words': () => const WordsScreen(),
    'speaking': () => const SpeakingScreen(),
    'guide': () => const ParentGuideScreen(),
  };

  const sizes = <String, Size>{
    'phone': Size(390, 844),
    'tablet': Size(800, 1280),
    'tv': Size(1280, 720),
  };

  for (final page in pages.entries) {
    for (final size in sizes.entries) {
      testWidgets('screenshot ${page.key}_${size.key}', (tester) async {
        tester.view.physicalSize = size.value;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prev = FlutterError.onError;
        FlutterError.onError = (_) {};
        final isLoggedOut = page.key == 'login';
        final state = isLoggedOut ? loggedOutState() : loggedInState();
        await tester.pumpWidget(
          wrapWithScope(state, page.value(), scaffold: !isLoggedOut),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        FlutterError.onError = prev;

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('${outDir.path}/${page.key}_${size.key}.png'),
        );
      }, timeout: const Timeout(Duration(seconds: 90)));
    }
  }

  testWidgets('screenshot challenge dialog', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final challenge = LevelChallenge.fromJson({
      'id': 'chal_1',
      'fromLevelId': 5,
      'toLevelId': 6,
      'fromLevelCode': 'P5',
      'toLevelCode': 'P6',
      'status': 'pending',
      'triggerReason': '核心内容已看满 3 遍（100%）',
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AlertDialogQ(challenge: challenge, onDecide: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('${outDir.path}/challenge_dialog_phone.png'),
    );
  }, timeout: const Timeout(Duration(seconds: 60)));
}
