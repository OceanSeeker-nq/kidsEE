import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models_growth.dart';
import 'package:sprout_family/screens/gacha_reveal.dart';
import 'package:sprout_family/theme.dart';

/// 扭蛋开蛋动画的视觉测试（阶段 1.1）。
///
/// 动画本身难以断言「好看」，但可以确保：
///   1. 三种稀有度都能渲染不崩、不溢出（稀有度决定光效与光环）
///   2. 窄屏（320）与宽屏（1280）都不溢出
///   3. 动画推进过程中不抛异常
void main() {
  GachaPullResult buildResult({
    String rarity = 'common',
    String emoji = '🌿',
    String name = '绿叶',
    bool isNew = true,
  }) {
    return GachaPullResult.fromJson({
      'decoration': {
        'id': 'deco_leaf',
        'code': 'leaf',
        'name': name,
        'emoji': emoji,
        'rarity': rarity,
        'costCoins': 10,
        'owned': true,
        'equipped': false,
      },
      'isNew': isNew,
      'netCost': 10,
      'refund': 0,
      'coinsAfter': 18,
    });
  }

  Widget wrap(Widget child) => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(backgroundColor: AppColors.cream, body: child),
      );

  for (final entry in <String, Size>{
    '窄屏 320x568': const Size(320, 568),
    '手机 390x844': const Size(390, 844),
    '平板 800x1280': const Size(800, 1280),
    '电视 1280x720': const Size(1280, 720),
  }.entries) {
    testWidgets('普通装饰渲染无溢出 · ${entry.key}', (tester) async {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var overflow = false;
      String? msg;
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('overflowed')) {
          overflow = true;
          msg = d.exceptionAsString();
        }
      };
      try {
        await tester.pumpWidget(wrap(Center(child: GachaRevealDialog(result: buildResult()))));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
      } finally {
        FlutterError.onError = prev;
      }
      expect(overflow, isFalse, reason: msg);
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  testWidgets('稀有待遇到不崩溃', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(Center(child: GachaRevealDialog(result: buildResult(rarity: 'rare', emoji: '🦋', name: '蝴蝶')))),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('传说级别带旋转光环不崩溃', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(Center(child: GachaRevealDialog(result: buildResult(rarity: 'epic', emoji: '⭐', name: '星星')))),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 160));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('重复抽到（非新品）文案正确', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(
        Center(
          child: GachaRevealDialog(
            result: GachaPullResult.fromJson({
              'decoration': {
                'id': 'deco_leaf',
                'code': 'leaf',
                'name': '绿叶',
                'emoji': '🌿',
                'rarity': 'common',
                'costCoins': 10,
                'owned': true,
                'equipped': false,
              },
              'isNew': false,
              'netCost': 7,
              'refund': 3,
              'coinsAfter': 11,
            }),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('又抽到一个'), findsOneWidget);
    expect(find.textContaining('返还 3 币'), findsOneWidget);
  });
}
