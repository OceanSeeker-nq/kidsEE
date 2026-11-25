import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/screens/recorder_feedback.dart';
import 'package:sprout_family/theme.dart';

/// 跟读反馈组件的测试（阶段 1.5）。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(backgroundColor: AppColors.cream, body: Center(child: child)),
      );

  group('星级映射', () {
    test('>=90 是 3 星', () => expect(StarRating.starsFor(95), 3));
    test('90 边界是 3 星', () => expect(StarRating.starsFor(90), 3));
    test('75-89 是 2 星', () => expect(StarRating.starsFor(80), 2));
    test('75 边界是 2 星', () => expect(StarRating.starsFor(75), 2));
    test('60-74 是 1 星', () => expect(StarRating.starsFor(65), 1));
    test('<60 是 0 星', () => expect(StarRating.starsFor(40), 0));
  });

  testWidgets('3 星渲染三颗实心星', (tester) async {
    await tester.pumpWidget(wrap(const StarRating(score: 95)));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(3));
  });

  testWidgets('2 星渲染 2 实心 + 1 空心', (tester) async {
    await tester.pumpWidget(wrap(const StarRating(score: 80)));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(2));
    expect(find.byIcon(Icons.star_outline_rounded), findsNWidgets(1));
  });

  testWidgets('0 星不显示空星，改显示鼓励文案', (tester) async {
    await tester.pumpWidget(wrap(const StarRating(score: 30)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('再大声一点试试～'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('波形组件不崩溃', (tester) async {
    await tester.pumpWidget(
      wrap(
        SizedBox(
          height: 52,
          width: 300,
          child: LiveWaveform(active: true, elapsed: const Duration(seconds: 3)),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('波形不活跃时不抛异常', (tester) async {
    await tester.pumpWidget(
      wrap(
        SizedBox(
          height: 52,
          width: 300,
          child: LiveWaveform(active: false, elapsed: Duration.zero),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}
