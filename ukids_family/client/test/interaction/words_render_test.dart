import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/screens/words_screen.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_state.dart';
import '../support/local_db_test_support.dart';

/// 验证词句库页的渲染行为，以及关键控件是否存在。
///
/// 单机模式下这一页直接读本地词库，所以先挂一份带词的内存库，
/// 这样它真的会走「全部 / 待复习 / 我的收藏 / 今日收获」四个 Tab 的数据路径。
void main() {
  late Database db;
  setUp(() async {
    db = await openTestLocalDb();
    await seedTestProfile(db);
    await seedTestWords(db, count: 6);
  });
  tearDown(() async {
    await closeTestLocalDb(db);
  });

  testWidgets('词句库页渲染出标题/统计/搜索框/Tab', (tester) async {
    await tester.pumpWidget(
      wrapWithScope(loggedInState(), const WordsScreen()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 标题
    expect(find.text('词句库'), findsWidgets, reason: '标题缺失');
    // 返回按钮
    expect(find.byTooltip('返回'), findsOneWidget, reason: '返回按钮缺失');
    // 我的录音入口
    expect(find.text('我的录音'), findsWidgets, reason: '我的录音入口缺失');
    // 搜索框
    expect(find.byType(TextField), findsWidgets, reason: '搜索框缺失');
    // 四个 Tab
    for (final t in ['全部', '待复习', '我的收藏', '今日收获']) {
      expect(find.text(t), findsWidgets, reason: 'Tab「$t」缺失');
    }
  });
}
