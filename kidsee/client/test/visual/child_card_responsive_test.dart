import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/models.dart';
import 'package:kidsee/ukids_child_theme.dart';
import 'package:kidsee/widgets/today_plan_mosaic.dart';

/// 儿童模式今日卡片必须**随屏幕自适应**，且保持原版宽高比。
///
/// 这条测试的意义：踩过坑。
/// 一开始按真机 1240px @560dpi 算「卡宽 206.6dp」写死在代码里，
/// 结果换密度（420dpi）布局就全错了。
///
/// 正确做法（来自 `_original_screenshots/ui-today.xml` 实测）：
/// 卡片「铺满卡片区高度」，宽度由高 × 宽高比（1.11）反推。
/// 一屏约露出 3 张卡，第 4 张在屏外，横向滑动切换。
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

  // 卡片区高度：模拟真实布局里「标题行下方到屏幕底部」的剩余高度。
  // 原版（`ui-today.xml`）卡片区 y≈85.4..324.3dp，高约 239dp。
  const cardAreaHeight = 239.0;

  Widget harness(Size size) => MediaQuery(
        data: MediaQueryData(size: size),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: cardAreaHeight,
                width: size.width,
                child: TodayPlanMosaic(
                  tasks: [task('t1'), task('t2'), task('t3'), task('t4')],
                  onPlay: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );

  /// 读出第一张卡的尺寸（卡根是 SizedBox，横向 ListView 会拉满父高，
  /// 所以量卡根的真实宽高）。
  Size cardSize(WidgetTester tester) {
    final card = find.byType(TodayCard).first;
    return tester.getSize(card);
  }

  testWidgets('卡宽高比恒等于原版（1.11），不写死 dp', (tester) async {
    // 卡片高度 = 可用高度，宽度 = 高 × 宽高比。
    // 在放不同屏宽、但相同卡片区高度的场景下，卡宽高比必须恒定。
    for (final size in const [
      Size(844, 390), // 手机横屏
      Size(1112, 834), // 平板横屏
      Size(1280, 720),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(harness(size));
      await tester.pump();

      final card = cardSize(tester);
      final aspect = card.width / card.height;
      expect(
        aspect,
        closeTo(UkidsChildRatio.cardAspect, 0.03),
        reason:
            '${size.width.toInt()}dp 宽屏下，卡宽高比应恒等于原版 ${UkidsChildRatio.cardAspect}，实测 $aspect',
      );
    }
  });

  testWidgets('卡片内部三段式不溢出（标题+封面+文字）', (tester) async {
    const size = Size(844, 390);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(size));
    await tester.pump();

    final card = cardSize(tester);
    expect(card.width, greaterThan(0), reason: '卡宽必须大于 0');
    expect(card.height, lessThanOrEqualTo(cardAreaHeight + 1),
        reason: '卡高不能超过卡片区高度');
  });
}
