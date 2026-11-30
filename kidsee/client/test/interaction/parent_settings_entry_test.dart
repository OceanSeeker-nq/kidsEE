import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/screens/parent_settings_screens.dart';
import 'package:kidsee/screens/parent_tabs_screens.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_state.dart';
import '../support/local_db_test_support.dart';

/// 交互回归：家长中心的「家长设置」入口必须能真的打开设置页。
///
/// 背景：这里曾经写的是 `setParentTab(3)` —— 家长中心只有 4 个 Tab
/// （启蒙 / 拓展 / 攻略 / 我的），第 3 个就是「我的」页，而
/// `ParentSettingsScreen` 根本不在任何 Tab 里、全项目也没被实例化过。
/// 所以点「家长设置 / 限制设置 / 管理」只会「切到当前所在的 Tab」，
/// 表现就是「点了没反应」，跟有没有导入过资源无关。
void main() {
  late Database db;
  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db);
  });
  tearDown(() async {
    await closeTestLocalDb(db);
  });

  /// 设置页要读 SQLite + 本地设置。sqflite 的 Future 在 fake_async 里
  /// 不会自己完成，所以必须借真实时钟跑一拍；也不能用 pumpAndSettle，
  /// 页面里有 AnimatedContainer 这类持续动画。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 600));
  }

  group('家长设置入口', () {
    testWidgets('「我的」页点「家长设置」能打开设置页', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 直接挂「我的」页最贴近真实路径：家长从 Tab 进来就是这里。
      // onOpenSettings 是外部注入的回调，这里给一个「压入设置页」的实现，
      // 验证的是「这个菜单项确实能触发打开设置页」这条契约。
      await tester.pumpWidget(
        wrapWithScope(
          loggedInState(),
          Builder(
            builder: (context) => ParentMineScreen(
              onOpenSettings: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ParentSettingsScreen()),
              ),
              onOpenContent: () {},
            ),
          ),
        ),
      );
      await settle(tester);

      expect(find.text('家长设置'), findsOneWidget, reason: '「我的」页应有「家长设置」入口');
      // 还没点，设置页不该出现。
      expect(find.byType(ParentSettingsScreen), findsNothing);

      await tester.tap(find.text('家长设置'));
      await settle(tester);

      // 点完必须真的把设置页推上来（而不是只切 Tab）。
      expect(
        find.byType(ParentSettingsScreen),
        findsOneWidget,
        reason: '点「家长设置」后应打开 ParentSettingsScreen',
      );
      expect(find.text('家庭设置'), findsWidgets);
    });
  });
}
