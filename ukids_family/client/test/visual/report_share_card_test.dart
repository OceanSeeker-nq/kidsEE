import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models_growth.dart';
import 'package:sprout_family/screens/report_share_card.dart';
import 'package:sprout_family/theme.dart';

/// 启蒙报告分享卡片的视觉测试。
///
/// 卡片是固定 720 宽的画布，用于「生成分享长图」。
/// 它不随屏幕变化，所以只需在一种屏幕尺寸下验证：
/// 1. 能正常渲染（不抛异常）
/// 2. 没有 RenderFlex 溢出
/// 3. 关键文字都在
/// 4. 空数据/超长名字不崩溃
void main() {
  LearningSummary buildSummary({int dayCount = 7, int interaction = 49}) {
    return LearningSummary.fromJson({
      'today': {
        'date': '2026-11-24',
        'wordsLearned': 3,
        'wordsMastered': 1,
        'wordsDue': 2,
        'recordings': 4,
        'avgScore': 88,
        'bestScore': 95,
        'tasksDone': 2,
        'tasksTotal': 3,
        'interaction': 7,
      },
      'week': {
        'startDate': '2026-11-18',
        'endDate': '2026-11-24',
        'days': List.generate(
          dayCount,
          (i) => {
            'date': '2026-11-${(18 + i).toString().padLeft(2, '0')}',
            'wordsLearned': i,
            'wordsMastered': 0,
            'wordsDue': i,
            'recordings': i,
            'avgScore': 80,
            'bestScore': 90,
            'tasksDone': 1,
            'tasksTotal': 2,
            'interaction': i * 2,
          },
        ),
        'totals': {
          'wordsLearned': 21,
          'wordsMastered': 7,
          'recordings': 28,
          'interaction': interaction,
          'avgScore': 85,
        },
      },
      'words': {'total': 22, 'mastered': 5, 'learning': 8},
      'speaking': {'total': 28, 'avgScore': 85},
    });
  }

  Widget wrap(Widget child) => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Center(child: child),
          ),
        ),
      );

  testWidgets('分享卡片渲染无溢出', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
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
      await tester.pumpWidget(
        wrap(
          ReportShareCard(
            childName: '朵朵',
            levelCode: 'P2',
            summary: buildSummary(),
            dateRange: '2026-11-18 ~ 2026-11-24',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    } finally {
      FlutterError.onError = prev;
    }

    expect(overflow, isFalse, reason: msg);

    // 关键文字都在
    expect(find.text('朵朵 的启蒙报告'), findsOneWidget);
    expect(find.text('P2 · 2026-11-18 ~ 2026-11-24'), findsOneWidget);
    expect(find.text('学习词汇'), findsOneWidget);
    expect(find.text('跟读次数'), findsOneWidget);
    expect(find.text('词汇掌握'), findsOneWidget);
    expect(find.text('5/22'), findsOneWidget);
    expect(find.text('小芽成长 · 家庭版'), findsOneWidget);

    // 指标值渲染正确（"21" 也出现在柱状图里，所以用 findsWidgets）
    expect(find.text('21'), findsWidgets); // wordsLearned
    expect(find.text('49'), findsWidgets); // interaction

    // 7 个日期标签的首尾
    expect(find.text('18'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
  });

  testWidgets('卡片固定 720 宽', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(
        ReportShareCard(
          childName: '朵朵',
          levelCode: 'P2',
          summary: buildSummary(),
          dateRange: '2026-11-18 ~ 2026-11-24',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final box = tester.getSize(find.byType(ReportShareCard));
    expect(box.width, 720);
    expect(box.height, greaterThan(300));
  });

  testWidgets('空数据不崩溃', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var overflow = false;
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) overflow = true;
    };
    try {
      await tester.pumpWidget(
        wrap(
          ReportShareCard(
            childName: '新小朋友',
            levelCode: '',
            summary: buildSummary(dayCount: 0, interaction: 0),
            dateRange: '',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    } finally {
      FlutterError.onError = prev;
    }
    expect(overflow, isFalse);
    expect(find.text('新小朋友 的启蒙报告'), findsOneWidget);
    expect(find.text('5/22'), findsOneWidget);
  });

  testWidgets('超长名字不溢出', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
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
      await tester.pumpWidget(
        wrap(
          ReportShareCard(
            childName: '一个名字特别特别特别长的小朋友',
            levelCode: 'P10',
            summary: buildSummary(),
            dateRange: '2026-09-01 ~ 2026-11-24',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    } finally {
      FlutterError.onError = prev;
    }
    expect(overflow, isFalse, reason: msg);
  });
}
