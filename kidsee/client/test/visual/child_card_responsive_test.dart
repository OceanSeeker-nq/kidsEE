import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/models.dart';
import 'package:kidsee/ukids_child_theme.dart';
import 'package:kidsee/widgets/today_plan_mosaic.dart';

/// 儿童模式今日卡片是**固定尺寸**（不随屏幕伸缩），内部三段式
/// 「标题行(39.1) + 封面(84, 宽高比1.984) + 内容(35.1)」。
///
/// 卡片宽高比 = 206.6 / 182.3 = 1.133（恒定）。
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
                  tasks: [task('t1'), task('t2'), task('t3')],
                  onPlay: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('卡片是固定尺寸，宽高比恒等于原版 1.133', (tester) async {
    // 卡片固定尺寸：宽 206.6 = 封面(84×1.984) + 内缩 40，
    // 高 182.2 = 39.1+8+84+8+35.1+8。不随屏幕尺寸变化。
    const expectedW = UkidsChildSize.cardCoverHeight * UkidsChildRatio.coverAspect + UkidsChildSize.cardPaddingH * 2;
    const expectedH = UkidsChildSize.cardTitleRowHeight +
        UkidsChildSize.cardCoverMarginTop +
        UkidsChildSize.cardCoverHeight +
        UkidsChildSize.cardCoverMarginTop +
        UkidsChildSize.cardContentHeight +
        UkidsChildSize.cardCoverMarginTop;

    final aspect = expectedW / expectedH;

    // 宽高比应恒等于原版 cardAspect（1.133）。
    expect(aspect, closeTo(UkidsChildRatio.cardAspect, 0.001));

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

  testWidgets('卡片内部三段式（标题+封面+文字）不溢出', (tester) async {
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
