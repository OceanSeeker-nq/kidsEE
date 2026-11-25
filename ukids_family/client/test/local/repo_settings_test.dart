// 家长端设置 / 档案 / 禁看 / 模板 / 导出 / 家长 PIN 的单元测试。
//
// 对应后端 routes.js 的这几组接口，全部走内存 SQLite。
// 重点验证：
//   * 设置白名单（不认识的键不写）
//   * `max_concurrent_play` 的 1–5 限制
//   * 建档 / 改档 / 归档（至少要留一个孩子）
//   * 禁看的增删 + 内容必须存在
//   * 家长 PIN 的首设 / 改 / 错 PIN 拒绝
//   * 导出不含 PIN

import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/local/repo_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/local_db_test_support.dart';

void main() {
  late Database db;
  late SettingsRepo repo;

  setUp(() async {
    db = await openTestLocalDb();
    repo = SettingsRepo(db);
    await seedTestProfile(db, id: 'child', levelId: 1);
    await seedTestContent(db, contentId: 'c1', episodeId: 'e1', levelId: 1);
  });

  tearDown(() async {
    await closeTestLocalDb(db);
  });

  group('家庭设置', () {
    test('更新白名单内的键会写入', () async {
      final res = await repo.updateSettings({'weekly_goal_min': '120'});
      final settings = Map<String, dynamic>.from(res['settings'] as Map);
      expect(settings['weekly_goal_min'], '120');
    });

    test('白名单外的键被忽略', () async {
      await repo.updateSettings({'hacker_key': 'x'});
      final res = await repo.settings();
      final settings = Map<String, dynamic>.from(res['settings'] as Map);
      expect(settings.containsKey('hacker_key'), isFalse);
    });

    test('max_concurrent_play 必须在 1–5', () async {
      final bad = await repo.updateSettings({'max_concurrent_play': '9'});
      expect(bad['error'], 'MAX_CONCURRENT_INVALID');
      final ok = await repo.updateSettings({'max_concurrent_play': '3'});
      expect(ok['error'], isNull);
    });

    test('settings() 不下发 parent_pin', () async {
      await repo.setParentPin(newPin: '1234');
      final res = await repo.settings();
      final settings = Map<String, dynamic>.from(res['settings'] as Map);
      expect(settings.containsKey('parent_pin'), isFalse);
    });
  });

  group('孩子设置', () {
    test('部分更新保留其它键', () async {
      await repo.updateProfileSettings('child', {'only_english': '1'});
      await repo.updateProfileSettings('child', {'autoplay_next': '1'});
      final res = await repo.profileSettings('child');
      final s = Map<String, dynamic>.from(res['settings'] as Map);
      expect(s['only_english'], '1');
      expect(s['autoplay_next'], '1');
    });
  });

  group('孩子档案', () {
    test('建档后列表能看到', () async {
      final created = await repo.createProfile({'name': '小宝', 'levelId': 3});
      expect(created['error'], isNull);
      final list = await repo.profiles();
      expect((list['items'] as List).length, 2); // seed 的 + 新建的
    });

    test('空名字被拒绝', () async {
      final r = await repo.createProfile({'name': '   '});
      expect(r['error'], 'NAME_REQUIRED');
    });

    test('越界的级别被钳到 1–24（与后端 asInt 一致）', () async {
      final high = await repo.createProfile({'name': '高', 'levelId': 99});
      expect(high['error'], isNull);
      expect((high['profile'] as Map)['currentLevelId'], 24);

      final low = await repo.createProfile({'name': '低', 'levelId': 0});
      expect((low['profile'] as Map)['currentLevelId'], 1);
    });

    test('改档改名字和级别', () async {
      final r = await repo.updateProfile('child', {
        'name': '朵朵',
        'currentLevelId': 4,
      });
      expect(r['error'], isNull);
      final p = Map<String, dynamic>.from(r['profile'] as Map);
      expect(p['name'], '朵朵');
      expect(p['currentLevelId'], 4);
    });

    test('只剩一个孩子时不允许归档', () async {
      final r = await repo.archiveProfile('child');
      expect(r['error'], 'LAST_PROFILE');
    });

    test('有两个孩子时可以归档一个', () async {
      await repo.createProfile({'name': '第二个', 'levelId': 2});
      final r = await repo.archiveProfile('child');
      expect(r['ok'], isTrue);
      final list = await repo.profiles();
      expect((list['items'] as List).length, 1);
    });
  });

  group('禁看内容', () {
    test('加禁看 → 列表有 → 删 → 空', () async {
      final add = await repo.addRestriction('child', 'c1', reason: '太吵');
      expect(add['ok'], isTrue);

      final list = await repo.restrictions('child');
      final items = list['items'] as List;
      expect(items.length, 1);
      expect((items.first as Map)['reason'], '太吵');

      await repo.removeRestriction('child', 'c1');
      expect((await repo.restrictions('child'))['items'], isEmpty);
    });

    test('不存在的内容被拒绝', () async {
      final r = await repo.addRestriction('child', 'nope');
      expect(r['error'], 'CONTENT_NOT_FOUND');
    });
  });

  group('家长 PIN', () {
    test('首次设置成功，之后校验通过', () async {
      expect(await repo.hasParentPin(), isFalse);
      final set = await repo.setParentPin(newPin: '1234');
      expect(set['ok'], isTrue);
      expect(await repo.hasParentPin(), isTrue);
      expect(await repo.verifyParentPin('1234'), isTrue);
      expect(await repo.verifyParentPin('0000'), isFalse);
    });

    test('非法 PIN 被拒绝', () async {
      final r = await repo.setParentPin(newPin: 'abc');
      expect(r['error'], 'PIN_INVALID');
      final short = await repo.setParentPin(newPin: '123');
      expect(short['error'], 'PIN_INVALID');
    });

    test('改 PIN 需要旧 PIN 正确', () async {
      await repo.setParentPin(newPin: '1234');
      final wrong = await repo.setParentPin(oldPin: '0000', newPin: '5678');
      expect(wrong['error'], 'PIN_WRONG');

      final ok = await repo.setParentPin(oldPin: '1234', newPin: '5678');
      expect(ok['ok'], isTrue);
      expect(await repo.verifyParentPin('5678'), isTrue);
    });
  });

  group('模板', () {
    test('没自定义过时返回全部级别的空模板', () async {
      final res = await repo.templates();
      final items = res['items'] as List;
      expect(items.length, 24);
      expect((items.first as Map)['items'], isEmpty);
    });

    test('保存后能读回', () async {
      await repo.updateTemplate(3, {
        'items': [
          {'stage': 'watch', 'min': 10},
        ],
      });
      final got = await repo.templateFor(3);
      expect(got, isNotNull);
      expect(got!.length, 1);
    });
  });

  group('导出', () {
    test('包含孩子和设置，不包含 PIN', () async {
      await repo.setParentPin(newPin: '1234');
      await repo.updateSettings({'weekly_goal_min': '90'});
      final data = await repo.exportData();

      expect(data['version'], 1);
      expect((data['profiles'] as List).length, 1);
      final settings = Map<String, dynamic>.from(data['settings'] as Map);
      expect(settings['weekly_goal_min'], '90');
      expect(settings.containsKey('parent_pin'), isFalse);
    });
  });

  group('家庭概览外壳', () {
    test('返回孩子数量', () async {
      final shell = await repo.familyOverviewShell();
      expect(shell['childCount'], 1);
      expect(shell['parentCount'], 1);
    });
  });
}
