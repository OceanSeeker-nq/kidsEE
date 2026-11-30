import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/adaptive_overlays.dart';
import 'package:kidsee/responsive.dart';
import 'package:kidsee/theme.dart';

/// 弹层策略与焦点交接测试。
///
/// 对应 design.md §12.2 缺口 #7（弹窗焦点交接）与 #8（BottomSheet 在 TV 上）。
///
/// 这块之前**零测试覆盖** —— 9 处 sheet 的降级路径从未被执行过，
/// 一旦改坏只有真机跑 TV 才能发现。这里把契约钉住。
void main() {
  /// 一个最小可用的宿主：给定 TV 标记与窗口宽度。
  Widget host({
    required double width,
    required bool isTv,
    required WidgetBuilder builder,
  }) {
    return TvFormFactor(
      isTv: isTv,
      child: MediaQuery(
        data: MediaQueryData(size: Size(width, 900)),
        child: MaterialApp(
          theme: buildTheme(),
          home: Builder(builder: builder),
        ),
      ),
    );
  }

  group('overlayKindFor —— 形态决定弹层类型', () {
    testWidgets('手机竖屏（compact）用底部弹层', (tester) async {
      late OverlayKind kind;
      await tester.pumpWidget(host(
        width: 400,
        isTv: false,
        builder: (context) {
          kind = overlayKindFor(context);
          return const SizedBox.shrink();
        },
      ));
      expect(kind, OverlayKind.sheet);
    });

    testWidgets('手机横屏（medium）仍用底部弹层', (tester) async {
      late OverlayKind kind;
      await tester.pumpWidget(host(
        width: 700,
        isTv: false,
        builder: (context) {
          kind = overlayKindFor(context);
          return const SizedBox.shrink();
        },
      ));
      expect(kind, OverlayKind.sheet);
    });

    testWidgets('平板（expanded）降级为对话框', (tester) async {
      // 宽屏上底部弹层会被拉成很宽的一条，用户预期也是「弹窗」。
      late OverlayKind kind;
      await tester.pumpWidget(host(
        width: 900,
        isTv: false,
        builder: (context) {
          kind = overlayKindFor(context);
          return const SizedBox.shrink();
        },
      ));
      expect(kind, OverlayKind.dialog);
    });

    testWidgets('TV 即使宽度只有 960dp 也必须用对话框', (tester) async {
      // 关键用例：TV 判定靠「是否 TV 形态」而不是宽度。
      // 1080p 电视逻辑宽约 960dp，落在 expanded 档，
      // 但如果没有 isTv 标记就会走 sheet —— 遥控器上焦点失控。
      late OverlayKind kind;
      await tester.pumpWidget(host(
        width: 960,
        isTv: true,
        builder: (context) {
          kind = overlayKindFor(context);
          return const SizedBox.shrink();
        },
      ));
      expect(kind, OverlayKind.dialog);
    });

    testWidgets('TV 窄宽度（异常情况）也强制对话框', (tester) async {
      late OverlayKind kind;
      await tester.pumpWidget(host(
        width: 500,
        isTv: true,
        builder: (context) {
          kind = overlayKindFor(context);
          return const SizedBox.shrink();
        },
      ));
      expect(kind, OverlayKind.dialog, reason: 'TV 形态优先级高于宽度');
    });
  });

  group('showAppSheet —— 降级不会崩', () {
    testWidgets('TV 下打开 sheet 实际渲染成 Dialog', (tester) async {
      await tester.pumpWidget(host(
        width: 960,
        isTv: true,
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                fallbackTitle: '选择内容',
                builder: (_) => const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('弹层内容'),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 内容正常显示。
      expect(find.text('弹层内容'), findsOneWidget);
      // 降级标题也显示。
      expect(find.text('选择内容'), findsOneWidget);
      // 关键：用 Dialog 承载，而不是 BottomSheet。
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('手机下打开 sheet 仍是 BottomSheet', (tester) async {
      await tester.pumpWidget(host(
        width: 400,
        isTv: false,
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                builder: (_) => const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('弹层内容'),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('弹层内容'), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('降级后长列表不会溢出（Flexible 包裹生效）', (tester) async {
      // 子代理标记的风险点：ListView.builder + 固定高度装进 Dialog 的
      // Flexible 里可能高度冲突。这里用长列表实测。
      await tester.pumpWidget(host(
        width: 960,
        isTv: true,
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                builder: (_) => SizedBox(
                  height: 400,
                  child: ListView.builder(
                    itemCount: 60,
                    itemBuilder: (_, i) => ListTile(title: Text('项目 $i')),
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('项目 0'), findsOneWidget);
      // 没有溢出异常（有的话测试会直接失败）。
      expect(tester.takeException(), isNull);
    });
  });

  group('showAppDialog —— 焦点交接', () {
    testWidgets('打开后焦点进入弹窗，关闭后回到触发元素', (tester) async {
      final trigger = FocusNode(debugLabel: 'trigger');
      addTearDown(trigger.dispose);

      await tester.pumpWidget(host(
        width: 400,
        isTv: false,
        builder: (context) => Scaffold(
          body: Center(
            child: Focus(
              focusNode: trigger,
              child: ElevatedButton(
                onPressed: () => showAppDialog<void>(
                  context: context,
                  anchorFocusNode: trigger,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('标题'),
                    content: TextField(autofocus: true),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));

      trigger.requestFocus();
      await tester.pump();

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('标题'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 关键：弹窗关了，焦点必须回到触发它的那个节点。
      expect(find.text('标题'), findsNothing);
      expect(
        FocusManager.instance.primaryFocus,
        trigger,
        reason: '弹窗关闭后焦点必须回到触发元素，否则遥控器会「失去焦点」',
      );
    });
  });
}
