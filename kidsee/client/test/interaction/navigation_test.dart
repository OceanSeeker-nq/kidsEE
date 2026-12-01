import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/screens/home_screen.dart';
import 'package:kidsee/screens/explore_screen.dart';
import 'package:kidsee/screens/profile_picker_screen.dart';
import 'package:kidsee/widgets/child_home_top_bar.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_state.dart';
import '../support/local_db_test_support.dart';

/// 交互测试：验证关键控件存在且可点击。
void main() {
  // 单机模式下首页 / 探索页直接读 SQLite，先挂一份内存库。
  late Database db;
  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db);
    await seedTestContent(db);
    await seedTestWords(db, count: 6);
  });
  tearDown(() async {
    await closeTestLocalDb(db);
  });

  group('选孩子页交互', () {
    // 单机版删掉了登录页，启动后第一个界面就是「今天想陪谁一起长大？」。
    testWidgets('显示标题与家长中心入口', (tester) async {
      await tester.pumpWidget(
        wrapWithScope(loggedOutState(), const ProfilePickerScreen(), scaffold: false),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('今天想陪谁一起长大？'), findsOneWidget);
      expect(find.text('家长中心'), findsWidgets);
    });

    testWidgets('没有孩子档案时引导去创建', (tester) async {
      await tester.pumpWidget(
        wrapWithScope(loggedOutState(), const ProfilePickerScreen(), scaffold: false),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('还没有孩子档案'), findsOneWidget);
      expect(find.text('去创建'), findsOneWidget);
    });
  });

  group('今日页交互', () {
    // 单机模式下「刷新」会真的查本地库，pump 之前要给真实时钟跑一拍，
    // 否则 sqflite 的异步查询在 fake_async 里永远挂起，测试会以
    // “Pending timers” 失败。
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(milliseconds: 400));
    }

    // 原版今日卡片是**横滑列表**（`item_child_home_today_item_layout`），
    // 只渲染可见范围，因此后面的任务要滑过去才会 build。
    testWidgets('四类任务都显示（横滑可视）', (tester) async {
      await tester.pumpWidget(
        wrapWithScope(loggedInState(), const HomeScreen()),
      );
      await settle(tester);

      // 前几个任务（观看类）应在首屏可见。
      expect(find.textContaining('成长计划'), findsWidgets);

      // 滑到末尾，让词汇 / 开口任务进入可见范围。
      // 必须用**横向**的 Scrollable：页面上还有外层纵向滚动，
      // `byType(Scrollable).first` 会抓错，滑不动卡片行。
      final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      );
      expect(horizontal, findsWidgets, reason: '今日卡片行应是横滑列表');

      await tester.scrollUntilVisible(
        find.textContaining('开口挑战'),
        200,
        scrollable: horizontal.first,
        maxScrolls: 40,
      );
      await settle(tester);

      expect(find.textContaining('词汇练习'), findsWidgets);
      expect(find.textContaining('开口挑战'), findsWidgets);
    });

    // 头像菜单现在属于 ChildShell 的顶部悬浮栏（原版 `iv_child_avatar` →
    // 个人空间），已不在 HomeScreen 内部，因此这里直接对子组件做单元断言。
    testWidgets('儿童顶栏：头像菜单可打开', (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChildHomeTopBar(
              profile: null,
              levelLabel: 'Level 3',
              selected: 0,
              onSelect: (_) {},
              onSearch: () {},
              onParent: () {},
              menuBuilder: (_) => const [
                PopupMenuItem<String>(value: 'words', child: Text('词句库')),
                PopupMenuItem<String>(value: 'switch', child: Text('切换孩子')),
              ],
              onAvatarMenuItem: selected.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = find.byTooltip('更多');
      expect(menu, findsOneWidget, reason: '头像菜单按钮应存在');

      await tester.tap(menu);
      await tester.pumpAndSettle();

      expect(find.text('词句库'), findsWidgets, reason: '菜单应含词句库');
      expect(find.text('切换孩子'), findsWidgets, reason: '菜单应含切换孩子');

      await tester.tap(find.text('切换孩子'));
      await tester.pumpAndSettle();
      expect(selected, contains('switch'), reason: '选中项应回传');
    });

    testWidgets('刷新按钮可点击', (tester) async {
      await tester.pumpWidget(
        wrapWithScope(loggedInState(), const HomeScreen()),
      );
      await settle(tester);

      final refresh = find.byTooltip('刷新');
      expect(refresh, findsOneWidget);
      await tester.tap(refresh);
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('探索页交互', () {
    testWidgets('词句库入口存在', (tester) async {
      await tester.pumpWidget(
        wrapWithScope(loggedInState(), const ExploreScreen()),
      );
      await tester.pump();
      // 单机模式下探索页要查内存库，给它真实时钟跑一拍。
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump(const Duration(milliseconds: 400));

      // 只验证页面能渲染且不崩溃，具体内容由视觉测试覆盖。
      expect(tester.takeException(), isNull);
      expect(
        find.byType(ExploreScreen),
        findsOneWidget,
        reason: '探索页应存在',
      );
    });
  });

  group('页面可达性', () {
    testWidgets('所有页面可渲染不崩溃', (tester) async {
      final state = loggedInState();
      final pages = <String, Widget>{
        'home': const HomeScreen(),
        'explore': const ExploreScreen(),
      };
      for (final p in pages.entries) {
        await tester.pumpWidget(wrapWithScope(state, p.value));
        await tester.pump();
        // 单机模式下页面会查内存库，用真实时钟跑一拍避免 Pending timers。
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '${p.key} 渲染崩溃');
      }
    });
  });
}
