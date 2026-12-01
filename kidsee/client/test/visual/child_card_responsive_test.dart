import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/models.dart';
import 'package:kidsee/ukids_child_theme.dart';
import 'package:kidsee/widgets/today_plan_mosaic.dart';

/// 儿童模式今日卡片：整卡纯色底 + 内嵌图区 + 白字（对齐参考图
/// `微信图片_20261201203718`）。
///
/// 卡片是固定尺寸（不随屏幕伸缩）：宽 207，高 220。
void main() {
  PlanTask task(String id) => PlanTask(
        id: id,
        mediaType: 'video',
        role: 'core',
        contentId: 'c1',
        episodeId: 'e1',
        title: 'Super Simple Songs · Where Is Baby',
        coverUrl: '',
        targetSec: 120,
        required: true,
        status: 'pending',
        progressSec: 0,
        progressPct: 0,
        canSwap: true,
        swapCount: 0,
      );

  Widget harness(Size size) => MediaQuery(
        data: MediaQueryData(size: size),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: TodayPlanMosaic(
                  groups: PlanGroup.fromTasks([
                    task('t1'),
                    task('t2'),
                    task('t3'),
                  ]),
                  onOpenGroup: (_) async {},
                  onPlayGroup: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('卡片是固定尺寸（大封面卡片）', (tester) async {
    const expectedW = UkidsChildSize.cardWidth;
    const expectedH = UkidsChildSize.cardHeight;

    // 在多个屏宽下渲染，卡片尺寸都应保持一致（固定尺寸不随屏变）。
    for (final size in const [
      Size(844, 390),
      Size(1112, 834),
      Size(1280, 720),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(harness(size));
      await tester.pump();

      final card = tester.getSize(find.byType(TodayCard).first);
      expect(card.width, closeTo(expectedW, 0.5),
          reason: '${size.width.toInt()}dp 宽屏下卡宽应固定为 $expectedW');
      expect(card.height, closeTo(expectedH, 0.5),
          reason: '${size.height.toInt()}dp 下卡高应固定为 $expectedH');
    }
  });

  testWidgets('卡片内部（标题+大封面+底部文字）不溢出', (tester) async {
    const size = Size(844, 390);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(size));
    await tester.pump();

    final card = tester.getSize(find.byType(TodayCard).first);
    expect(card.width, greaterThan(0), reason: '卡宽必须大于 0');
    expect(card.height, greaterThan(0), reason: '卡高必须大于 0');
  });
}
