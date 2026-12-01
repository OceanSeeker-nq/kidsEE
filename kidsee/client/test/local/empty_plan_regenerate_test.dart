import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/local/local_app.dart';
import 'package:kidsee/local/local_resources.dart';
import 'package:kidsee/local/local_time.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/local_db_test_support.dart';

/// 回归测试：**空计划必须能自愈**。
///
/// 踩过的坑：先导入内容包但排课没进来 → 生成了一次空计划（0 个任务）。
/// 之后补导资源、重启 App，`ensurePlan` 发现「计划已存在」就直接返回，
/// 导致今日页永远没有任务，用户无法自愈。
///
/// 修复：已存在的计划如果**一条任务都没有**，丢掉重建。
///
/// 用真实 P1 manifest（`testdata/p1remote.json`，2 部内容 / 30 集 / 90 条排课）
/// 做数据源，避免演示数据的字段不全导致误判。
void main() {
  final manifestPath =
      'C:/Users/whyli/Desktop/ukids/kidsee/testdata/p1remote.json';

  late Database db;

  setUp(() async {
    db = await openTestLocalDb();
    if (!File(manifestPath).existsSync()) {
      fail('缺少测试数据：$manifestPath');
    }
    final res = LocalResources.testInstance(db);
    await res.import(
      File(manifestPath).readAsStringSync(),
      name: 'P1',
      remember: false,
    );
    await seedTestProfile(db, levelId: 1, name: 'test');
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  test('已存在的空计划会被重新生成', () async {
    final app = await LocalApp.instance();
    final date = logicalDate();

    // 1. 手工插一个「空计划」（模拟旧版本生成的坏数据）
    await db.insert('daily_plans', <String, Object?>{
      'id': 'empty_plan_1',
      'profile_id': 'child_duoduo',
      'plan_date': date,
      'level_id': 1,
      'status': 'pending',
      'enabled_stages': '["watch","listen","word","speak"]',
      'rewarded': 0,
      'generated_at': nowIso(),
    });

    final before = await db.query(
      'daily_tasks',
      where: 'plan_id = ?',
      whereArgs: <Object?>['empty_plan_1'],
    );
    expect(before, isEmpty, reason: '前置条件：计划里确实没有任务');

    // 2. 调 todayPlan —— 应该发现空计划并重建
    final plan = await app.todayPlan(1, 'child_duoduo', date);
    final tasks = (plan['tasks'] as List?) ?? const [];

    expect(tasks, isNotEmpty, reason: '空计划应被自动重建，而不是一直返回空');
    expect(plan['id'], isNot('empty_plan_1'), reason: '应换成新的 plan id');

    final old = await db.query(
      'daily_plans',
      where: 'id = ?',
      whereArgs: <Object?>['empty_plan_1'],
    );
    expect(old, isEmpty, reason: '旧空计划应从 daily_plans 表里删掉');
  });

  test('已有任务的计划不会被重建', () async {
    final app = await LocalApp.instance();
    final date = logicalDate();

    final first = await app.todayPlan(1, 'child_duoduo', date);
    final firstTasks = (first['tasks'] as List?) ?? const [];
    expect(firstTasks, isNotEmpty, reason: 'P1 数据应能生成任务');

    final second = await app.todayPlan(1, 'child_duoduo', date);
    expect(
      second['id'],
      first['id'],
      reason: '有任务的计划应被复用，不能每次都重建（会丢进度）',
    );
  });
}
