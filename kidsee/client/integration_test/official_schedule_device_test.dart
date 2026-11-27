import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:kidsee/local/local_importer.dart';
import 'package:kidsee/local/manifest.dart';
import 'package:kidsee/local/repo_plan.dart';
import 'package:kidsee/local/resource_package.dart';
import 'package:kidsee/local/schema.dart';
import 'package:kidsee/local/seed_skeleton.dart';

/// 在真机/模拟器上跑：解压真实的官方 P13 包 → 导入 → 验证排课与官方一致。
///
/// 跑法（先把包推到设备）：
///   adb push E:\video-res\out\official-pack\P13.kidsee /sdcard/Download/P13.kidsee
///   flutter test integration_test/official_schedule_device_test.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const packPath = '/sdcard/Download/P13.kidsee';

  testWidgets('P13 包：解压 → 导入 → 第 1 天排课与官方一致', (tester) async {
    if (!File(packPath).existsSync()) {
      markTestSkipped('设备上没有 $packPath，先 adb push');
      return;
    }

    // ---- 1. 解压（这一步以前会 Out of Memory）----
    final targetDir = '${Directory.systemTemp.path}/p13_extract';
    final extract = await extractResourcePackage(
      zipPath: packPath,
      targetDir: targetDir,
    );
    expect(extract.ok, isTrue, reason: '解压失败：${extract.errors}');
    expect(
      extract.errors.join(' ').toLowerCase(),
      isNot(contains('memory')),
      reason: '2.3GB 的包不能因为内存爆掉而失败',
    );
    expect(extract.manifestText, isNotNull);

    // ---- 2. 导入 ----
    final parsed = parseManifest(extract.manifestText!);
    expect(parsed.ok, isTrue, reason: 'manifest 解析失败：${parsed.errors}');

    final db = await openDatabase(
      ':memory:',
      version: kSchemaVersion,
      onCreate: (d, v) async {
        for (final sql in kCreateStatements) {
          await d.execute(sql);
        }
        await seedSkeleton(d);
      },
    );
    addTearDown(db.close);

    final stats = await LocalImporter(db).import(
      parsed.manifest!,
      sourceId: 'device-test',
    );
    expect(stats.schedule, 60, reason: 'P13 官方排课应为 60 行');
    expect(stats.contents, 1);
    expect(stats.episodes, 20);

    // ---- 3. 验证第 1 天 ----
    final repo = PlanRepo(db);
    await db.insert('profiles', {
      'id': 'kid',
      'name': '宝宝',
      'avatar': '🌱',
      'color': '#3F8B60',
      'current_level_id': 13,
      'stars': 0,
      'archived': 0,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    });

    expect(await repo.planDayNo('kid', 13, '2026-01-01'), 1);

    final plan = await repo.ensurePlan('kid', '2026-01-01', 13);
    final watchTitles = (plan['tasks'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .where((t) => t['taskKind'] == 'watch')
        .map((t) {
      final title = (t['title'] as String?) ?? '';
      final idx = title.lastIndexOf(' · ');
      return idx >= 0 ? title.substring(idx + 3) : title;
    }).toList(growable: false);

    // 官方 P13 day 1 = Polly parrot / Hide and seek
    expect(watchTitles, <String>['Polly parrot', 'Hide and seek']);
  }, timeout: const Timeout(Duration(minutes: 25)));
}
