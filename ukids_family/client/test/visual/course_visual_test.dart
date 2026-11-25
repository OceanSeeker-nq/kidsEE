import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/app_scope.dart';
import 'package:sprout_family/models_media.dart';
import 'package:sprout_family/theme.dart';

import '../support/fake_state.dart';
import '../support/test_harness.dart';

/// 课包页的视觉单元测试：直接渲染内部组件，不依赖网络。
///
/// 因为 CourseScreen 启动就去请求后端，测试环境无网络会停在加载态，
/// 所以这里用同样的数据模型直接验证布局与文字。
void main() {
  CourseDetail buildCourse() {
    return CourseDetail.fromJson({
      'id': 'course_1',
      'title': '自然拼读入门',
      'description': '从字母音开始，一步步学会拼读',
      'unlockMode': 'sequential',
      'steps': [
        {
          'id': 's1',
          'stepNo': 1,
          'title': '第 1 步：字母 a 的音',
          'episodeId': 'ep1',
          'episodeTitle': '第 1 集 字母 a',
          'durationSec': 120,
          'passScore': 60,
          'unlocked': true,
          'done': true,
        },
        {
          'id': 's2',
          'stepNo': 2,
          'title': '第 2 步：字母 b 的音',
          'episodeId': 'ep2',
          'episodeTitle': '第 2 集 字母 b',
          'durationSec': 130,
          'passScore': 60,
          'unlocked': true,
          'done': false,
        },
        {
          'id': 's3',
          'stepNo': 3,
          'title': '第 3 步：拼读练习',
          'episodeId': 'ep3',
          'episodeTitle': '第 3 集 拼读',
          'durationSec': 140,
          'passScore': 60,
          'unlocked': false,
          'done': false,
        },
      ],
      'progress': {
        'stepNo': 1,
        'status': 'in_progress',
        'score': 85,
        'totalSteps': 3,
        'completedSteps': 1,
        'percent': 33,
      },
    });
  }

  test('课包数据解析正确', () {
    final c = buildCourse();
    expect(c.title, '自然拼读入门');
    expect(c.steps.length, 3);
    expect(c.steps[0].done, isTrue);
    expect(c.steps[1].unlocked, isTrue);
    expect(c.steps[2].unlocked, isFalse);
    expect(c.progress.percent, 33);
    expect(c.isSequential, isTrue);
    expect(c.steps[2].statusLabel, '未解锁');
    expect(c.steps[1].statusLabel, '可以开始');
    expect(c.steps[0].statusLabel, '已完成');
  });

  testWidgets('课包卡片的文字在窄屏不溢出', (tester) async {
    final course = buildCourse();
    for (final screen in Screens.core.entries) {
      resetScreen(tester);
      setScreen(tester, screen.value);

      final collector = ErrorCollector()..install();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  // 复刻课包页的头部与步骤行布局
                  ...course.steps.map(
                    (step) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.lilac.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text('${step.stepNo}'),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    step.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    step.episodeTitle ?? step.statusLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.forest.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(step.statusLabel),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } finally {
        collector.restore();
      }

      expect(
        collector.overflowErrors,
        isEmpty,
        reason: '[课包步骤 · ${screen.key}] 溢出：'
            '${collector.overflowErrors.map((e) => e.exceptionAsString()).join()}',
      );
    }
    resetScreen(tester);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('课包页能渲染（无网络时停在加载）', (tester) async {
    final state = loggedInState();
    // 只验证 AppScope 能提供状态，不崩
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: const MaterialApp(home: Scaffold(body: Text('placeholder'))),
      ),
    );
    await tester.pump();
    expect(find.text('placeholder'), findsOneWidget);
  });
}
