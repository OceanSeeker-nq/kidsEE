import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/app_state.dart';
import 'package:kidsee/local/local_app.dart';
import 'package:kidsee/local/local_resources.dart';
import 'package:kidsee/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/support/fake_state.dart';
import '../test/support/font_loader.dart';
import '../test/support/local_db_test_support.dart';

/// 用**真实 P1 资源包的 manifest** 跑通「导入 → 生成今日计划 → 渲染今日页」，
/// 验证 UI 能按每日数据自动适配。
///
/// 数据来源：`_apk_share/P1-3day.kidsee` 里的 `manifest.json`
/// （已抽到 `kidsee/testdata/p1/manifest.json`，32KB，不含视频）：
///   1 部内容 / 9 集 / 124 词 / 3 天排课，每天 3 集。
///
/// 每天 3 集视频 + 词汇练习 + 开口挑战 = 5 个任务，
/// 正好触发「三卡拼图 + 下方追加行」的分支。
void main() {
  final outDir = Directory(
    'C:/Users/whyli/Desktop/ukids/kidsee/docs/screenshots/child-mode',
  );

  setUpAll(() async {
    // 测试环境禁止真实网络：封面是相对路径，`Image.network` 会发起 HTTP
    // 请求并挂起。这里让所有请求立即失败，图片走 errorBuilder 的占位图。
    HttpOverrides.global = _NoNetworkHttpOverrides();
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    await loadTestFonts();
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });

  late Database db;

  setUp(() async {
    db = await openTestLocalDb();
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  // 三端各跑一遍：验证同一份每日数据在手机/平板/TV 上都能自动适配。
  // 儿童模式是**强制横屏**，所以手机 / 平板都用横屏尺寸。
  const sizes = <String, Size>{
    'phone': Size(844, 390), // 390×844 手机横过来
    'tablet': Size(1112, 834), // 834×1112 平板横过来
    'tv': Size(1280, 720),
  };

  for (final entry in sizes.entries) {
    testWidgets('P1 真实数据驱动今日页（${entry.key}）', (tester) async {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // ── 1. 导入真实 manifest + 2. 建孩子 + 3. 生成计划 ──────
      //
      // 全部包在 `tester.runAsync` 里：`testWidgets` 默认用 FakeAsync，
      // sqflite 的 await 永远收不到回调，直接挂死（已经踩过：测试卡到超时被杀）。
      final data = await tester.runAsync(() async {
        final resources = LocalResources.testInstance(db);
        LocalResources.resetForTest(db);
        final imported = await resources.import(
          _loadP1Manifest(),
          name: 'P1 资源',
          remember: false,
        );

        await seedTestProfile(db, levelId: 1, name: '朵朵');

        final app = await LocalApp.instance();
        final plan = await app.plans.ensurePlan('child_duoduo', _today(), 1);
        return (imported.stats, plan);
      });
      final stats = data!.$1;
      expect(stats.contents, 1);
      expect(stats.episodes, 9);
      expect(stats.schedule, 9, reason: '3 天 × 3 集');
      expect(stats.words, greaterThan(0));

      final rawTasks = (data.$2['tasks'] as List?) ?? const [];

      // ── 4. 断言：每日数据真的驱动了任务列表 ─────────────────
      final kinds = rawTasks
          .cast<Map>()
          .map((t) => (t['taskKind'] ?? t['task_kind'] ?? '').toString())
          .toList();
      final watch = kinds.where((k) => k == 'watch').length;
      final word = kinds.where((k) => k == 'word').length;

      expect(watch, 3, reason: 'P1 第 1 天官方排课 3 集 → 3 个观看任务');
      expect(word, greaterThanOrEqualTo(1), reason: '应有词汇练习');
      expect(
        rawTasks.length,
        greaterThan(3),
        reason: '任务 > 3，应触发「三卡拼图 + 追加行」布局',
      );

      // ── 5. 渲染 ──────────────────────────────────────────────
      final state = loggedInState(levelId: 1);
      await tester.runAsync(() => state.loadHome());
      expect(state.home, isNotNull, reason: '真实数据应能拼出 HomeData');

      await tester.pumpWidget(wrapWithScope(state, const ChildShell()));
      await tester.pump();
      // ChildShell 里 IndexedStack 会同时 build 探索页，它会异步查本地库。
      // 给真实时钟让它跑完，否则 tearDown 关库时它还在查（already closed）。
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump(const Duration(milliseconds: 400));

      // ── 6. 断言：UI 真的渲染了 P1 的真实内容 ────────────────
      // 第 1 天 3 集全部出现在三卡拼图里（前 3 个任务）。
      expect(
        find.textContaining('10 Little Bicycles'),
        findsWidgets,
        reason: '首屏应能看到 P1 第 1 天第 1 集',
      );

      await expectLater(
        find.byType(ChildShell),
        matchesGoldenFile('${outDir.path}/p1_today_${entry.key}.png'),
      );

      // 原版今日卡片是**横滑列表**（`item_child_home_today_item_layout`），
      // 只渲染可见范围；后面的任务要滑过去才会 build。
      // 注意：页面上有多个 Scrollable（外层纵向 + 卡片横滑），
      // 必须精确定位到“横向”那一个，否则滑错了方向。
      final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      );
      expect(horizontal, findsWidgets, reason: '今日卡片行应是横滑列表');

      // 逐个滑过去验收（用 `scrollUntilVisible`，不同屏宽下卡片宽/总长不同，
      // 一次大 drag 会在窄屏因回弹停在中间）。
      // 注意顺序：后一个会滑出前一个的可见范围，所以从小到大验。
      Future<void> reach(String text) async {
        await tester.scrollUntilVisible(
          find.textContaining(text),
          200,
          scrollable: horizontal.first,
          maxScrolls: 40,
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.textContaining(text),
          findsWidgets,
          reason: '滑到该位置应能看到「$text」',
        );
      }

      await reach('10 Little Buses');
      await reach('Where Is Baby');
      await reach('词汇练习');
      await reach('开口挑战');

      // 卸载 widget，停掉所有还在跑的查询，避免 tearDown 关库时抛异常。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}

/// 读取 P1 manifest fixture。
String _loadP1Manifest() {
  final fixture = File(
    'C:/Users/whyli/Desktop/ukids/kidsee/testdata/p1/manifest.json',
  );
  if (!fixture.existsSync()) {
    fail('找不到 P1 manifest fixture：${fixture.path}');
  }
  return fixture.readAsStringSync();
}

String _today() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '${now.year}-$m-$d';
}

/// 拦截所有 HTTP 请求，立即失败。
class _NoNetworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FailingHttpClient();
}

class _FailingHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      throw const SocketException('测试环境禁止网络');

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;

  @override
  void noSuchMethod(Invocation invocation) {}
}
