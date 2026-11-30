import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/screens/explore_screen.dart';
import 'package:kidsee/screens/growth_screen.dart';
import 'package:kidsee/screens/home_screen.dart';
import 'package:kidsee/screens/me_screen.dart';
import 'package:kidsee/screens/words_screen.dart';
import 'package:kidsee/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_state.dart';
import '../support/local_db_test_support.dart';
import '../support/test_harness.dart';

/// 深色主题回归。
///
/// 这一层要回答的问题是：**把组件从 `AppColors.*`（浅色专用值）
/// 迁到 `context.palette.*` 之后，深色下会不会出现浅底深字 / 亮白块 / 溢出。**
///
/// 只靠 `flutter analyze` 抓不到颜色错，靠浅色视觉测试也抓不到 ——
/// 浅色下两个色板的值是**完全一致**的，所以必须单独跑一遍深色。
void main() {
  late Database db;
  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db);
    await seedTestContent(db);
    await seedTestContent(
      db,
      contentId: 'cnt_audio',
      episodeId: 'ep_audio_1',
      type: 'audio',
    );
    await seedTestWords(db, count: 6);
  });
  tearDown(() async {
    await closeTestLocalDb(db);
  });

  group('色板契约', () {
    test('light 与迁移前的 Primitive 值逐一相等（浅色零视觉差异）', () {
      const p = AppPalette.light;
      expect(p.backgroundPrimary, PrimitiveColors.cream);
      expect(p.surfacePrimary, PrimitiveColors.paper);
      expect(p.textPrimary, PrimitiveColors.ink);
      expect(p.textSecondary, PrimitiveColors.inkSoft);
      expect(p.borderDefault, PrimitiveColors.line);
      expect(p.brandPrimary, PrimitiveColors.forest);
      expect(p.brandSubtle, PrimitiveColors.selectedTint);
      expect(p.accent, PrimitiveColors.sun);
      expect(p.focusRing, PrimitiveColors.sun);
      expect(p.success, PrimitiveColors.moss);
      expect(p.isDark, isFalse);
    });

    test('dark 与 light 的每个语义字段都不同（防止漏映射）', () {
      const l = AppPalette.light;
      const d = AppPalette.dark;
      // 每一对都必须真的换过色，否则深色下会出现「深底上还是浅色值」。
      expect(d.backgroundPrimary, isNot(l.backgroundPrimary));
      expect(d.surfacePrimary, isNot(l.surfacePrimary));
      expect(d.surfaceSecondary, isNot(l.surfaceSecondary));
      expect(d.textPrimary, isNot(l.textPrimary));
      expect(d.textSecondary, isNot(l.textSecondary));
      expect(d.borderDefault, isNot(l.borderDefault));
      expect(d.brandPrimary, isNot(l.brandPrimary));
      expect(d.brandSubtle, isNot(l.brandSubtle));
      expect(d.focusRing, isNot(l.focusRing));
      expect(d.isDark, isTrue);
    });

    test('深色下文字与背景对比度足够（≥7:1，AAA）', () {
      const d = AppPalette.dark;
      expect(_contrast(d.textPrimary, d.backgroundPrimary), greaterThan(7));
      expect(_contrast(d.textPrimary, d.surfacePrimary), greaterThan(7));
      expect(_contrast(d.textSecondary, d.surfacePrimary), greaterThan(4.5));
      // 品牌绿在深底上也要能看清（按钮文字是 onBrandPrimary）。
      expect(_contrast(d.onBrandPrimary, d.brandPrimary), greaterThan(4.5));
    });

    test('深色下卡片不会比页面底色更暗（层级靠「越靠前越亮」）', () {
      const d = AppPalette.dark;
      double lum(Color c) => c.computeLuminance();
      expect(lum(d.surfacePrimary), greaterThan(lum(d.backgroundPrimary)));
      expect(lum(d.surfaceSecondary), greaterThan(lum(d.surfacePrimary)));
      expect(lum(d.surfaceRaised), greaterThan(lum(d.surfaceSecondary)));
    });

    test('内容分类紫在两种主题下都从背景里分得出来（≥3:1）', () {
      // 这是内容分类的识别色，若和背景糊在一起就失去「区分类别」的作用。
      expect(
        _contrast(AppPalette.light.categoryPurple, AppPalette.light.surfacePrimary),
        greaterThan(3),
      );
      expect(
        _contrast(AppPalette.dark.categoryPurple, AppPalette.dark.surfacePrimary),
        greaterThan(3),
      );
    });

    test('金色语义槽：浅色下 dataGoldStrong 比 dataGold 深，深色下反而更亮', () {
      // 浅色底上「强调」要靠更深才跳；深色底上再加深就看不清了，必须反过来变亮。
      expect(
        AppPalette.light.dataGoldStrong.computeLuminance(),
        lessThan(AppPalette.light.dataGold.computeLuminance()),
      );
      expect(
        AppPalette.dark.dataGoldStrong.computeLuminance(),
        greaterThan(AppPalette.dark.dataGold.computeLuminance()),
      );
    });

    test('提醒卡在深色下不可能是浅黄（否则会出现刺眼白卡）', () {
      expect(
        AppPalette.dark.warningSurface.computeLuminance(),
        lessThan(0.2),
        reason: '深色提醒卡应该是暗金底，不是浅黄',
      );
      // 提示文字压在提醒卡底上仍然要读得清。
      expect(
        _contrast(AppPalette.dark.dataGoldStrong, AppPalette.dark.warningSurface),
        greaterThan(4.5),
      );
    });

    test('浅色下新槽与旧 Primitive 逐位相同（保证零视觉差异）', () {
      expect(AppPalette.light.categoryPurple, PrimitiveColors.lilac);
      expect(AppPalette.light.dataGold, PrimitiveColors.inkGold);
      expect(AppPalette.light.dataGoldStrong, PrimitiveColors.inkGoldDeep);
    });
  });

  group('色板注入', () {
    testWidgets('context.palette 跟随 ThemeData 的明暗', (tester) async {
      late AppPalette seen;
      Widget probe() => Builder(
            builder: (context) {
              seen = context.palette;
              return const SizedBox.shrink();
            },
          );

      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: probe()),
      );
      expect(seen.isDark, isFalse);

      // 注意：必须换一个 key，否则 Flutter 会把旧的 Element 复用下去，
      // 虽然 Builder 会重跑，但用 fresh tree 更接近真实的「切主题」场景。
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('dark'),
          theme: buildTheme(brightness: Brightness.dark),
          home: probe(),
        ),
      );
      await tester.pumpAndSettle();
      expect(seen.isDark, isTrue);
    });

    testWidgets('嵌套 Theme 能覆盖外层色板（分享卡强制浅色的场景）', (tester) async {
      late AppPalette outer;
      late AppPalette inner;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) {
              outer = context.palette;
              return Theme(
                data: buildTheme(),
                child: Builder(builder: (context) {
                  inner = context.palette;
                  return const SizedBox.shrink();
                }),
              );
            },
          ),
        ),
      );
      expect(outer.isDark, isTrue);
      expect(inner.isDark, isFalse);
    });
  });

  group('三形态主题真的被用起来', () {
    test('TV 的字阶整体比手机大 8%', () {
      final mobile = buildTheme(formFactor: FormFactor.mobile);
      final tv = buildTheme(formFactor: FormFactor.tv);
      final m = mobile.textTheme.bodyLarge!.fontSize!;
      final t = tv.textTheme.bodyLarge!.fontSize!;
      expect(t / m, closeTo(1.08, 0.01));
    });

    test('平板用更舒展的密度（不与手机同档）', () {
      final mobile = buildTheme(formFactor: FormFactor.mobile);
      final tablet = buildTheme(formFactor: FormFactor.tablet);
      expect(tablet.visualDensity, isNot(mobile.visualDensity));
    });

    test('TV 的正文字号确实比手机大（不是硬编码常量）', () {
      // 组件拿 theme.textTheme.xxx 就自动跟着形态走；
      // 这个测试锁住「字阶来自主题而不是写死 17」这个契约。
      final phone = buildTheme(formFactor: FormFactor.mobile).textTheme;
      final tv = buildTheme(formFactor: FormFactor.tv).textTheme;
      expect(tv.titleLarge!.fontSize! > phone.titleLarge!.fontSize!, isTrue);
      expect(tv.headlineSmall!.fontSize! > phone.headlineSmall!.fontSize!, isTrue);
    });
  });

  // 关键页面在深色下的多尺寸无溢出回归。
  final targets = <String, Widget Function()>{
    '今日页': () => const HomeScreen(),
    '探索页': () => const ExploreScreen(),
    '成长页': () => const GrowthScreen(),
    '我的页': () => const MeScreen(),
    '词句库': () => const WordsScreen(),
  };

  for (final entry in targets.entries) {
    testWidgets('${entry.key} · 深色下多尺寸无溢出', (tester) async {
      for (final screen in Screens.core.entries) {
        final state = loggedInState();
        final collector = await renderAt(
          tester,
          wrapWithDarkScope(state, entry.value()),
          size: screen.value,
        );
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        final overflows = collector.overflowErrors;
        if (overflows.isNotEmpty) {
          final msg = overflows.map((e) => e.exceptionAsString()).join('\n---\n');
          fail('[${entry.key} · ${screen.key} · 深色] 溢出：\n$msg');
        }
      }
    });
  }
}

/// WCAG 2.x 相对对比度。
double _contrast(Color fg, Color bg) {
  final l1 = fg.computeLuminance();
  final l2 = bg.computeLuminance();
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}
