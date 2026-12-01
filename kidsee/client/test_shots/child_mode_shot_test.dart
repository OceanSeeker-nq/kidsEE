import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/main.dart';

import '../test/support/fake_state.dart';
import '../test/support/font_loader.dart';

/// 儿童模式（今日 / 探索）三端截图，用于对照原版小小优趣的像素规格。
///
/// 与 `screenshot_all_test.dart` 的区别：那边只渲染**单个页面**，
/// 拿不到 ChildShell 的顶部悬浮栏；这里渲染**完整 shell**，
/// 才能看到「头像 / 胶囊 Tab / 搜索+家长」这一整条原版顶栏。
///
/// 刷新方式：
/// ```bash
/// flutter test test_shots/child_mode_shot_test.dart --update-goldens
/// ```
void main() {
  final outDir = Directory(
    'C:/Users/whyli/Desktop/ukids/kidsee/docs/screenshots/child-mode',
  );

  setUpAll(() async {
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    await loadTestFonts();
  });

  const sizes = <String, Size>{
    // 儿童模式**强制横屏**，所以手机 / 平板都用横屏尺寸。
    'phone': Size(844, 390),
    'tablet': Size(1112, 834),
    'tv': Size(1280, 720),
  };

  for (final size in sizes.entries) {
    testWidgets('child mode ${size.key}', (tester) async {
      tester.view.physicalSize = size.value;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrapWithScope(loggedInState(), const ChildShell()),
      );
      // 单机模式首页要查内存库，给真实时钟跑一拍再截图。
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump(const Duration(milliseconds: 500));

      await expectLater(
        find.byType(ChildShell),
        matchesGoldenFile('${outDir.path}/today_${size.key}.png'),
      );
    });
  }
}
