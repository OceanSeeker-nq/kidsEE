import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/screens/parent_screens.dart';
import 'package:sprout_family/screens/parent_tabs_screens.dart';

import '../support/fake_state.dart';

/// 验证家长中心三个新 Tab 页能单独渲染。
void main() {
  testWidgets('ParentGrowScreen 能渲染', (tester) async {
    final state = loggedInState(parentVerified: true);
    await tester.pumpWidget(wrapWithScope(state, const ParentGrowScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'ParentGrowScreen 渲染崩溃');
    expect(find.text('拓展'), findsWidgets);
  });

  testWidgets('ParentGuideScreen 能渲染', (tester) async {
    final state = loggedInState(parentVerified: true);
    await tester.pumpWidget(wrapWithScope(state, const ParentGuideScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'ParentGuideScreen 渲染崩溃');
    expect(find.text('攻略'), findsWidgets);
  });

  testWidgets('ParentMineScreen 能渲染', (tester) async {
    final state = loggedInState(parentVerified: true);
    await tester.pumpWidget(
      wrapWithScope(
        state,
        ParentMineScreen(onOpenSettings: () {}, onOpenContent: () {}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'ParentMineScreen 渲染崩溃');
    expect(find.text('我的'), findsWidgets);
  });

  testWidgets('ParentShell 能渲染（已验证）', (tester) async {
    final state = loggedInState(parentVerified: true);
    // 单机版没有 parentToken，家长区只看 parentVerified：
    // 已验证 → 直接进四个 Tab；未验证 → 显示「家长验证已过期」。
    await tester.pumpWidget(wrapWithScope(state, const ParentShell()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'ParentShell 渲染崩溃');
    expect(find.text('启蒙'), findsWidgets);
    expect(find.text('拓展'), findsWidgets);
  });

  testWidgets('ParentShell 未验证时提示重新验证', (tester) async {
    final state = loggedInState(parentVerified: false);
    await tester.pumpWidget(wrapWithScope(state, const ParentShell()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('家长验证已过期'), findsOneWidget);
  });
}
