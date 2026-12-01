import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/main.dart';
import '../test/support/fake_state.dart';
import '../test/support/font_loader.dart';

void main() {
  final outDir = Directory('C:/Users/whyli/Desktop/ukids/kidsee/docs/screenshots/child-mode');
  setUpAll(() async {
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    await loadTestFonts();
  });
  const sizes = <String, Size>{
    'phone': Size(844, 390),
    'tablet': Size(1112, 834),
    'tv': Size(1280, 720),
  };
  for (final e in sizes.entries) {
    testWidgets('explore ${e.key}', (tester) async {
      tester.view.physicalSize = e.value;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrapWithScope(loggedInState(), const ChildShell()));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump(const Duration(milliseconds: 400));
      // 切到探索 tab
      await tester.tap(find.text('探索').first);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(ChildShell),
          matchesGoldenFile('${outDir.path}/explore_${e.key}.png'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}
