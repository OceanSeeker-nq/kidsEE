import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kidsee/local/local_importer.dart';
import 'package:kidsee/local/manifest.dart';
import 'package:kidsee/local/repo_plan.dart';
import 'package:kidsee/local/schema.dart';
import 'package:kidsee/local/seed_skeleton.dart';

/// 用**真实的官方 P1 / P13 manifest**跑一遍端到端，验证：
///   1. 导入后 official_schedule 行数与官方一致
///   2. ensurePlan 生成的看任务与该天官方排课逐条一致
///   3. 每一天都对得上（不是只有 day 1）
///
/// manifest 由 build_resource.py --official 生成。找不到就 skip，
/// 保证在没跑过打包的机器上测试依然能过。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const packDir = r'E:\video-res\out\official-pack';

  late Database db;

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: kSchemaVersion,
        onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
        onCreate: (d, v) async {
          for (final sql in kCreateStatements) {
            await d.execute(sql);
          }
          await seedSkeleton(d);
        },
      ),
    );
  });

  tearDown(() async => db.close());

  for (final phase in ['P1', 'P13']) {
    final path = '$packDir\\$phase.manifest.json';
    final exists = File(path).existsSync();

    group('$phase 官方排课端到端', skip: exists ? null : '未找到 $path', () {
      late Map<String, dynamic> manifest;
      late int level;

      setUp(() async {
        manifest = jsonDecode(await File(path).readAsString())
            as Map<String, dynamic>;
        level = (manifest['schedule'] as List).first['level'] as int;

        final parsed = parseManifest(
          await File(path).readAsString(),
        );
        expect(parsed.ok, isTrue, reason: 'manifest: ${parsed.errors}');
        await LocalImporter(db).import(parsed.manifest!, sourceId: 'official');
      });

      test('导入的排课行数与 manifest 一致', () async {
        final expected = manifest['schedule'] as List;
        final rows = await db.query('official_schedule');
        expect(rows.length, expected.length);
      });

      test('每一天的任务都与官方排课逐条一致', () async {
        final repo = PlanRepo(db);
        final schedule = manifest['schedule'] as List;
        final maxDay = schedule
            .map((s) => s['day'] as int)
            .reduce((a, b) => a > b ? a : b);

        // 官方排课：day -> [episode...]（按 seq）
        final expected = <int, List<String>>{};
        for (final s in schedule) {
          final day = s['day'] as int;
          expected.putIfAbsent(day, () => <String>[]).add(s['episode'] as String);
        }

        for (var day = 1; day <= maxDay; day++) {
          // 每天都用一个新档案，保证 planDayNo 从 1 走到 maxDay
          final pid = 'child_d$day';
          await db.insert('profiles', {
            'id': pid,
            'name': '宝宝$day',
            'avatar': '🌱',
            'color': '#3F8B60',
            'current_level_id': level,
            'stars': 0,
            'archived': 0,
            'created_at': DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          });

          // 把排课推进到第 day 天：先建 day-1 天的占位计划
          for (var i = 1; i < day; i++) {
            await db.insert('daily_plans', {
              'id': 'plan_${pid}_$i',
              'profile_id': pid,
              'plan_date': '2026-01-${i.toString().padLeft(2, '0')}',
              'level_id': level,
              'status': 'completed',
              'enabled_stages': '["watch"]',
              'rewarded': 1,
              'generated_at': DateTime.now().toIso8601String(),
            });
          }

          final date = '2026-01-${day.toString().padLeft(2, '0')}';
          final plan = await repo.ensurePlan(pid, date, level);

          final watchTitles = (plan['tasks'] as List<Object?>)
              .cast<Map<String, Object?>>()
              .where((t) => t['taskKind'] == 'watch')
              .map((t) {
            // title_snapshot 形如「内容 · 集名」
            final title = (t['title'] as String?) ?? '';
            final idx = title.lastIndexOf(' · ');
            return idx >= 0 ? title.substring(idx + 3) : title;
          }).toList(growable: false);

          expect(
            watchTitles,
            expected[day],
            reason: '$phase day $day 的播放列表与官方不一致',
          );
        }
      }, timeout: const Timeout(Duration(minutes: 5)));
    });
  }
}
