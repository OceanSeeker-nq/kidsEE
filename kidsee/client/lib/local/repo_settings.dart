/// 家长端设置与档案管理的本地实现。
///
/// 翻译自后端 `server/src/routes.js` 的这几组接口：
///   * `/profiles*`（建档 / 改档 / 归档）
///   * `/settings`（家庭级设置）
///   * `/profiles/:id/settings`（孩子级设置）
///   * `/profiles/:id/restrictions`（禁看内容）
///   * `/admin/templates`（排课模板）
///   * `/family/overview`（家长首页聚合）
///   * `/export`（家庭数据导出）
///
/// **不加新表**：全部读写已有的 `profiles` / `profile_settings` /
/// `app_settings` / `content_restrictions`。
///
/// 与后端的差异：
///   * 没有 `users` 表，所以「多家长账号」整块不存在（单机只有一个家长）。
///   * 家长 PIN 存在 `app_settings['parent_pin']`，纯本地校验，没有令牌。
///   * `plan_templates` 表在单机 schema 里不存在，模板改用
///     `app_settings['template_<levelId>']` 存一个 JSON 串（见 [templateFor]）。
///   * 导出不含 `users` / 令牌 / PIN 哈希（本地本来就没有）。
library;

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';
import 'repo_plan.dart';

/// 家庭级设置里「允许家长修改」的键（对齐后端 `PUT /settings` 的 allowed 列表）。
///
/// 不在这个白名单里的键会被 [SettingsRepo.updateSettings] 忽略 —— 防误写。
const Set<String> kEditableSettingKeys = <String>{
  'only_english',
  'default_mode',
  'tv_mode',
  'weekly_goal_min',
  'child_lock',
  'limit_level_browse',
  'max_devices',
  'daily_reminder',
  'max_concurrent_play',
};

/// 家长 PIN 在 `app_settings` 里的键名。
const String kParentPinKey = 'parent_pin';

/// 导出文件里写的应用名（[exportData] 会写 `kidsee`）。
///
/// 改名前的版本写的是 `SproutFamily`，导入时两个都认。
const String kDataFileAppName = 'kidsee';
const String kLegacyDataFileAppName = 'SproutFamily';

/// 支持的导出文件版本。
///
/// 版本号只用于「读不懂就拒绝」，不做自动迁移 —— 跨版本迁移应该
/// 由新版本代码加一个 upgrader，而不是在导入时猜。
const int kDataFileVersion = 1;

/// 导入时要清空并恢复的「用户数据表」，按外键依赖顺序排列。
///
/// **不包含**：
///   * `contents` / `episodes` / `words` / `episode_subtitles` /
///     `official_schedule` / `resource_sources` —— 内容库是资源包导入的事，
///     混进数据备份会把用户辛苦导入的素材搞乱
///   * `levels` / `badges` / `decorations` —— 软件内置骨架
///   * `app_settings` 里的 `parent_pin` / `schema_version` —— 设备级，不随快照走
const List<String> kImportTablesInOrder = <String>[
  'daily_tasks',
  'daily_plans',
  'quota_usage',
  'watch_progress',
  'content_progress',
  'word_progress',
  'word_favorites',
  'recordings',
  'growth_house',
  'profile_badges',
  'profile_decorations',
  'favorites',
  'playlist_items',
  'playlists',
  'collection_items',
  'collections',
  'course_progress',
  'course_steps',
  'courses',
  'level_challenges',
  'placement_results',
  'dubbing_works',
  'content_restrictions',
  'profile_settings',
  'profiles',
];

/// `exportData()` 里的 JSON 键 → 数据库表名。
///
/// 导出用的是 JSON 里好读的驼峰键，落库要换回蛇形表名。
/// 不在这个映射里的键会被忽略（未来版本新增字段不会把旧代码搞崩）。
const Map<String, String> kExportKeyToTable = <String, String>{
  'quotaUsage': 'quota_usage',
  'dailyPlans': 'daily_plans',
  'dailyTasks': 'daily_tasks',
  'watchProgress': 'watch_progress',
  'contentProgress': 'content_progress',
  'wordProgress': 'word_progress',
  'wordFavorites': 'word_favorites',
  'recordings': 'recordings',
  'growth': 'growth_house',
  'badges': 'profile_badges',
  'decorations': 'profile_decorations',
  'favorites': 'favorites',
  'playlists': 'playlists',
  'playlistItems': 'playlist_items',
  'collections': 'collections',
  'collectionItems': 'collection_items',
  'courses': 'courses',
  'courseSteps': 'course_steps',
  'courseProgress': 'course_progress',
  'challenges': 'level_challenges',
  'placementResults': 'placement_results',
  'dubbingWorks': 'dubbing_works',
  'restrictions': 'content_restrictions',
};

/// 一次导入的结果。
class ImportDataResult {
  ImportDataResult({
    required this.profiles,
    required this.restored,
    required this.skipped,
    required this.warnings,
  });

  /// 恢复了几个孩子。
  final int profiles;

  /// 表名 → 成功写入的行数。
  final Map<String, int> restored;

  /// 因为外键/主键问题被跳过的行数（总数）。
  final int skipped;

  /// 人能读的提示（含跳过原因）。
  final List<String> warnings;

  /// 写入的总行数。
  int get totalRows => restored.values.fold(0, (a, b) => a + b);

  bool get ok => profiles > 0;

  /// 给 UI 用的一句话摘要。
  String get summary {
    final parts = <String>[
      '$profiles 个孩子',
      '$totalRows 条记录',
    ];
    if (skipped > 0) parts.add('跳过 $skipped 行');
    return parts.join(' / ');
  }
}

/// 导入失败（文件不可读、版本不支持、内容为空）。
///
/// 与「部分行跳过」区分开：跳到行只是 warning，这个类是整体不可导。
class ImportDataException implements Exception {
  ImportDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 「这个键没传」的哨兵值。
///
/// 用哨兵而不是 `null`：调用方可能想显式传 `null` 清空某个字段
/// （例如把生日清掉），这时 `body['birthDate'] == null` 和「没传」必须区分开。
const Object kUndefined = _Undefined();

class _Undefined {
  const _Undefined();
}

/// 家庭设置 + 档案管理的本地数据层。
class SettingsRepo {
  SettingsRepo(this._db);

  final Database _db;

  /* ================================================================== */
  /* 家庭级设置（app_settings）                                           */
  /* ================================================================== */

  /// 全部家庭设置。返回 `{settings: {...}}`（对齐 `GET /settings`）。
  ///
  /// `storage` 是后端的 OSS 状态，单机没有，给一个固定结构让页面不发慌。
  Future<Map<String, dynamic>> settings() async {
    final map = await _readAll('app_settings');
    // PIN 不下发给 UI，避免被顺手打印到日志里。
    map.remove(kParentPinKey);
    return <String, dynamic>{
      'settings': map,
      'storage': <String, dynamic>{'enabled': false, 'provider': 'local'},
    };
  }

  /// 更新家庭设置。只接受 [kEditableSettingKeys] 里的键。
  ///
  /// 对齐后端行为：值统一转成字符串存；`max_concurrent_play` 限 1–5。
  /// 返回 `{settings: {...}}`，或 `{error: ...}`。
  Future<Map<String, dynamic>> updateSettings(Map<String, dynamic> incoming) async {
    final concurrent = incoming['max_concurrent_play'];
    if (concurrent != null) {
      final n = int.tryParse('$concurrent');
      if (n == null || n < 1 || n > 5) {
        return <String, dynamic>{'error': 'MAX_CONCURRENT_INVALID'};
      }
    }
    await _db.transaction((txn) async {
      for (final key in kEditableSettingKeys) {
        if (!incoming.containsKey(key)) continue;
        await _putSettingTxn(txn, key, '${incoming[key]}');
      }
    });
    return settings();
  }

  /* ================================================================== */
  /* 孩子级设置（profile_settings）                                       */
  /* ================================================================== */

  /// 某个孩子的全部设置。返回 `{settings: {...}}`（对齐 `/profiles/:id/settings`）。
  Future<Map<String, dynamic>> profileSettings(String profileId) async {
    final rows = await _db.query(
      'profile_settings',
      columns: <String>['key', 'value'],
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
    );
    return <String, dynamic>{
      'settings': <String, String>{
        for (final r in rows) r['key'] as String: r['value'] as String? ?? '',
      },
    };
  }

  /// 更新孩子设置（部分更新，只写传入的键）。
  Future<Map<String, dynamic>> updateProfileSettings(
    String profileId,
    Map<String, dynamic> changes,
  ) async {
    await _db.transaction((txn) async {
      for (final entry in changes.entries) {
        await txn.insert(
          'profile_settings',
          <String, Object?>{
            'profile_id': profileId,
            'key': entry.key,
            'value': '${entry.value}',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    return profileSettings(profileId);
  }

  /* ================================================================== */
  /* 孩子档案（profiles）                                                 */
  /* ================================================================== */

  /// 全部未归档的孩子（对齐 `GET /profiles`）。返回 `{items: [...]}`。
  Future<Map<String, dynamic>> profiles() async {
    final rows = await _db.query(
      'profiles',
      where: 'archived = 0',
      orderBy: 'created_at',
    );
    return <String, dynamic>{
      'items': rows.map(_publicProfile).toList(growable: false),
    };
  }

  /// 建档。返回 `{profile: {...}}` 或 `{error: ...}`。
  Future<Map<String, dynamic>> createProfile(Map<String, dynamic> body) async {
    final name = (body['name'] ?? '').toString().trim();
    if (name.isEmpty) return <String, dynamic>{'error': 'NAME_REQUIRED'};

    final levelId =
        (int.tryParse('${body['currentLevelId'] ?? body['levelId'] ?? 1}') ?? 1)
            .clamp(1, 24);
    final levelExists = await _db.query(
      'levels',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[levelId],
      limit: 1,
    );
    if (levelExists.isEmpty) return <String, dynamic>{'error': 'LEVEL_NOT_FOUND'};

    final birth = (body['birthDate'] ?? '').toString();
    final birthDate =
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(birth) ? birth : null;

    final now = nowIso();
    final id =
        'child_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    await _db.insert('profiles', <String, Object?>{
      'id': id,
      'name': name,
      'avatar': _trim(body['avatar'], 8) ?? '🌱',
      'color': _trim(body['color'], 16) ?? '#F4A261',
      'birth_date': birthDate,
      'current_level_id': levelId,
      'stars': 0,
      'archived': 0,
      'created_at': now,
      'updated_at': now,
    });
    return <String, dynamic>{'profile': await _publicProfileById(id)};
  }

  /// 改档（部分更新）。返回 `{profile: {...}}` 或 `{error: ...}`。
  Future<Map<String, dynamic>> updateProfile(
    String profileId,
    Map<String, dynamic> body,
  ) async {
    final exists = await _db.query(
      'profiles',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    if (exists.isEmpty) return <String, dynamic>{'error': 'PROFILE_NOT_FOUND'};

    final values = <String, Object?>{};
    if (body['name'] != kUndefined) {
      final name = (body['name'] ?? '').toString().trim();
      if (name.isEmpty) return <String, dynamic>{'error': 'NAME_REQUIRED'};
      values['name'] = name;
    }
    if (body['avatar'] != kUndefined) {
      values['avatar'] = _trim(body['avatar'], 8) ?? '🌱';
    }
    if (body['color'] != kUndefined) {
      values['color'] = _trim(body['color'], 16) ?? '#F4A261';
    }
    if (body['birthDate'] != kUndefined) {
      final birth = (body['birthDate'] ?? '').toString();
      values['birth_date'] =
          RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(birth) ? birth : null;
    }
    if (body['currentLevelId'] != kUndefined || body['levelId'] != kUndefined) {
      final raw = body['currentLevelId'] ?? body['levelId'];
      final levelId = (int.tryParse('$raw') ?? 1).clamp(1, 24);
      final levelExists = await _db.query(
        'levels',
        columns: <String>['id'],
        where: 'id = ?',
        whereArgs: <Object?>[levelId],
        limit: 1,
      );
      if (levelExists.isEmpty) return <String, dynamic>{'error': 'LEVEL_NOT_FOUND'};
      values['current_level_id'] = levelId;
    }

    if (values.isNotEmpty) {
      values['updated_at'] = nowIso();
      await _db.update(
        'profiles',
        values,
        where: 'id = ?',
        whereArgs: <Object?>[profileId],
      );
    }
    return <String, dynamic>{'profile': await _publicProfileById(profileId)};
  }

  /// 归档（软删）。至少保留一个孩子。返回 `{ok: true}` 或 `{error: ...}`。
  Future<Map<String, dynamic>> archiveProfile(String profileId) async {
    final active =
        await _db.rawQuery('SELECT COUNT(1) AS n FROM profiles WHERE archived = 0');
    final count = toInt(active.first['n']);
    if (count <= 1) return <String, dynamic>{'error': 'LAST_PROFILE'};
    await _db.update(
      'profiles',
      <String, Object?>{'archived': 1, 'updated_at': nowIso()},
      where: 'id = ?',
      whereArgs: <Object?>[profileId],
    );
    return <String, dynamic>{'ok': true};
  }

  /* ================================================================== */
  /* 禁看内容（content_restrictions）                                     */
  /* ================================================================== */

  /// 某个孩子被禁看的内容列表。返回 `{items: [...]}`（内容摘要 + 原因）。
  Future<Map<String, dynamic>> restrictions(String profileId) async {
    final rows = await _db.rawQuery(
      'SELECT c.*, l.code AS level_code, l.stage, r.reason, r.created_at AS restricted_at,\n'
      "       (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count\n"
      'FROM content_restrictions r\n'
      'JOIN contents c ON c.id = r.content_id\n'
      'JOIN levels l ON l.id = c.level_id\n'
      'WHERE r.profile_id = ?\n'
      'ORDER BY r.created_at DESC',
      <Object?>[profileId],
    );
    return <String, dynamic>{
      'items': rows
          .map((row) => <String, dynamic>{
                'id': row['id'],
                'type': row['type'],
                'title': row['title'],
                'subtitle': row['subtitle'] ?? '',
                'coverUrl': row['cover_url'] ?? '',
                'levelId': toInt(row['level_id']),
                'levelCode': row['level_code'] ?? '',
                'stage': row['stage'] ?? '',
                'category': row['category'] ?? '',
                'episodeCount': toInt(row['episode_count']),
                'reason': row['reason'] ?? '',
                'restrictedAt': row['restricted_at'],
              })
          .toList(growable: false),
    };
  }

  /// 加一条禁看。内容必须存在且在架。返回 `{ok: true}` 或 `{error: ...}`。
  Future<Map<String, dynamic>> addRestriction(
    String profileId,
    String contentId, {
    String reason = '',
  }) async {
    final content = await _db.query(
      'contents',
      columns: <String>['id'],
      where: "id = ? AND status = 'active'",
      whereArgs: <Object?>[contentId],
      limit: 1,
    );
    if (content.isEmpty) return <String, dynamic>{'error': 'CONTENT_NOT_FOUND'};
    await _db.insert(
      'content_restrictions',
      <String, Object?>{
        'profile_id': profileId,
        'content_id': contentId,
        'reason': reason.trim(),
        'created_at': nowIso(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return <String, dynamic>{'ok': true};
  }

  /// 取消一条禁看。
  Future<Map<String, dynamic>> removeRestriction(
    String profileId,
    String contentId,
  ) async {
    await _db.delete(
      'content_restrictions',
      where: 'profile_id = ? AND content_id = ?',
      whereArgs: <Object?>[profileId, contentId],
    );
    return <String, dynamic>{'ok': true};
  }

  /* ================================================================== */
  /* 排课模板                                                            */
  /* ================================================================== */

  /// 全部级别的模板（对齐 `GET /admin/templates`）。
  ///
  /// 单机没有 `plan_templates` 表，从 `app_settings['template_<levelId>']`
  /// 读 JSON；没有自定义过就返回空 items（页面会用默认值）。
  Future<Map<String, dynamic>> templates() async {
    final levels = await _db.query('levels', orderBy: 'sort, id');
    final items = <Map<String, dynamic>>[];
    for (final level in levels) {
      final levelId = toInt(level['id']);
      final raw = await _db.query(
        'app_settings',
        columns: <String>['value'],
        where: 'key = ?',
        whereArgs: <Object?>['template_$levelId'],
        limit: 1,
      );
      items.add(<String, dynamic>{
        'levelId': levelId,
        'levelCode': level['code'],
        'name': level['name'],
        'items': raw.isEmpty ? const <Object?>[] : _decodeList(raw.first['value']),
      });
    }
    return <String, dynamic>{'items': items};
  }

  /// 某个级别的模板定义。没有自定义过返回 null。
  Future<List<Object?>?> templateFor(int levelId) async {
    final raw = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>['template_$levelId'],
      limit: 1,
    );
    return raw.isEmpty ? null : _decodeList(raw.first['value']);
  }

  /// 保存某个级别的模板。
  Future<Map<String, dynamic>> updateTemplate(
    int levelId,
    Map<String, dynamic> body,
  ) async {
    final items = body['items'];
    await _db.insert(
      'app_settings',
      <String, Object?>{
        'key': 'template_$levelId',
        'value': jsonEncode(items ?? const <Object?>[]),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return templates();
  }

  /* ================================================================== */
  /* 家长 PIN（纯本地校验）                                               */
  /* ================================================================== */

  /// 是否已经设置过家长 PIN。
  Future<bool> hasParentPin() async {
    final rows = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>[kParentPinKey],
      limit: 1,
    );
    return rows.isNotEmpty && (rows.first['value'] as String? ?? '').isNotEmpty;
  }

  /// 设置 / 首次设置家长 PIN。`newPin` 必须是 4–8 位数字。
  ///
  /// 已设置过时必须提供正确的 [oldPin]（对齐后端 `change-parent-pin`）。
  Future<Map<String, dynamic>> setParentPin({
    String? oldPin,
    required String newPin,
  }) async {
    if (!RegExp(r'^\d{4,8}$').hasMatch(newPin)) {
      return <String, dynamic>{'error': 'PIN_INVALID'};
    }
    final configured = await hasParentPin();
    if (configured) {
      final ok = await verifyParentPin(oldPin ?? '');
      if (!ok) return <String, dynamic>{'error': 'PIN_WRONG'};
    }
    await _putSetting(kParentPinKey, newPin);
    return <String, dynamic>{'ok': true};
  }

  /// 强行重设 PIN（不需要旧 PIN）。
  ///
  /// 对应后端「忘了 PIN → 用家庭登录密码重设」里「密码已验证」之后那一步。
  /// 单机没有登录密码，所以由调用方确保已经确认过身份。
  Future<bool> forceParentPin(String newPin) async {
    if (!RegExp(r'^\d{4,8}$').hasMatch(newPin)) return false;
    await _putSetting(kParentPinKey, newPin);
    return true;
  }

  /// 校验家长 PIN。
  Future<bool> verifyParentPin(String pin) async {
    final rows = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>[kParentPinKey],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.first['value'] as String? ?? '') == pin;
  }

  /* ================================================================== */
  /* 导出                                                                */
  /* ================================================================== */

  /// 家庭数据导出（对齐 `GET /export`，去掉 users / 令牌 / PIN）。
  ///
  /// 结果可以直接 `jsonEncode` 写文件，换设备时导入用（导入暂未实现）。
  Future<Map<String, dynamic>> exportData() async {
    Future<List<Map<String, Object?>>> all(String table) => _db.query(table);

    final profiles = await all('profiles');
    final profileSettingsRows = await all('profile_settings');
    final settingsMap = await _readAll('app_settings');
    settingsMap.remove(kParentPinKey);

    return <String, dynamic>{
      'exportedAt': nowIso(),
      'app': 'SproutFamily',
      'version': 1,
      'settings': settingsMap,
      'profiles': <Map<String, dynamic>>[
        for (final p in profiles)
          <String, dynamic>{
            ..._publicProfile(p),
            'settings': <String, String>{
              for (final s in profileSettingsRows)
                if (s['profile_id'] == p['id'])
                  s['key'] as String: s['value'] as String? ?? '',
            },
          },
      ],
      'quotaUsage': await all('quota_usage'),
      'dailyPlans': await all('daily_plans'),
      'dailyTasks': await all('daily_tasks'),
      'watchProgress': await all('watch_progress'),
      'contentProgress': await all('content_progress'),
      'wordProgress': await all('word_progress'),
      'wordFavorites': await all('word_favorites'),
      'recordings': await all('recordings'),
      'growth': await all('growth_house'),
      'badges': await all('profile_badges'),
      'decorations': await all('profile_decorations'),
      'favorites': await all('favorites'),
      'playlists': await all('playlists'),
      'playlistItems': await all('playlist_items'),
      'collections': await all('collections'),
      'collectionItems': await all('collection_items'),
      'courses': await all('courses'),
      'courseSteps': await all('course_steps'),
      'courseProgress': await all('course_progress'),
      'challenges': await all('level_challenges'),
      'placementResults': await all('placement_results'),
      'dubbingWorks': await all('dubbing_works'),
      'restrictions': await all('content_restrictions'),
    };
  }

  /// 导入 [exportData] 产出的 JSON，恢复家庭数据。
  ///
  /// **这是破坏性操作**：会先清空所有用户数据表（孩子、计划、进度…），
  /// 再按快照重建。内容库（`contents` / `episodes` / `words`）**不动** ——
  /// 那些是资源包导入的事，不应该被数据备份覆盖。
  ///
  /// 全程一个事务：任何致命错误都整体回滚，不会留下半截数据。
  /// 单行写入失败（外键 / 主键冲突）只跳过该行并记入 [ImportDataResult.warnings]。
  ///
  /// 家长 PIN 不被覆盖：它属于「这台设备」，不属于「这份数据」。
  Future<ImportDataResult> importData(Map<String, dynamic> json) async {
    // ---- 1. 先拍一下文件本身对不对（不写库，错了早点返回） ----
    final version = json['version'];
    if (version is! num || version.toInt() != kDataFileVersion) {
      throw ImportDataException(
        '不支持的数据版本：${version ?? "（缺失）"}（当前只支持 $kDataFileVersion）',
      );
    }

    final warnings = <String>[];
    final app = json['app']?.toString();
    if (app != null &&
        app != kDataFileAppName &&
        app != kLegacyDataFileAppName) {
      warnings.add('数据来自「$app」，不是本应用导出的，已尝试导入');
    }

    final rawProfiles = json['profiles'];
    if (rawProfiles is! List || rawProfiles.isEmpty) {
      throw ImportDataException('文件里没有任何孩子档案，无法导入');
    }

    // ---- 2. 把 JSON 拆成「表名 → 行列表」 ----
    // profiles 特殊处理：里面内嵌了 settings，要拆成两张表。
    final rowsByTable = <String, List<Map<String, Object?>>>{};
    final profileSettingsRows = <Map<String, Object?>>[];
    final profileRows = <Map<String, Object?>>[];
    var malformedProfiles = 0;

    for (final raw in rawProfiles) {
      if (raw is! Map) {
        malformedProfiles++;
        continue;
      }
      final p = Map<String, dynamic>.from(raw);
      final id = p['id']?.toString() ?? '';
      if (id.isEmpty) {
        malformedProfiles++;
        continue;
      }
      final now = nowIso();
      profileRows.add(<String, Object?>{
        'id': id,
        'name': p['name']?.toString() ?? '孩子',
        'avatar': p['avatar']?.toString() ?? '🌱',
        'color': p['color']?.toString() ?? '#F4A261',
        'birth_date': p['birthDate'],
        'current_level_id': _levelOr1(p['currentLevelId']),
        'stars': toInt(p['stars']),
        'archived': 0,
        'created_at': p['createdAt']?.toString() ?? now,
        'updated_at': now,
      });

      final s = p['settings'];
      if (s is Map) {
        for (final e in s.entries) {
          profileSettingsRows.add(<String, Object?>{
            'profile_id': id,
            'key': e.key.toString(),
            'value': e.value?.toString() ?? '',
          });
        }
      }
    }
    if (malformedProfiles > 0) {
      warnings.add('有 $malformedProfiles 个孩子档案格式不对，已跳过');
    }
    if (profileRows.isEmpty) {
      throw ImportDataException('文件里没有任何可用的孩子档案');
    }
    rowsByTable['profiles'] = profileRows;
    rowsByTable['profile_settings'] = profileSettingsRows;

    // 其它表：JSON 键 → 表名，逐行转成 Map<String, Object?>
    for (final entry in kExportKeyToTable.entries) {
      final value = json[entry.key];
      if (value is! List) continue;
      final rows = <Map<String, Object?>>[];
      for (final raw in value) {
        if (raw is Map) rows.add(Map<String, Object?>.from(raw));
      }
      rowsByTable[entry.value] = rows;
    }

    // 家庭设置：保留本机的 PIN 与 schema_version。
    final settingsJson = json['settings'];
    final settingRows = <Map<String, Object?>>[];
    if (settingsJson is Map) {
      for (final e in settingsJson.entries) {
        final key = e.key.toString();
        if (key == kParentPinKey || key == 'schema_version') continue;
        settingRows.add(<String, Object?>{
          'key': key,
          'value': e.value?.toString() ?? '',
        });
      }
    }

    // ---- 3. 在一个事务里清空 + 重建 ----
    final restored = <String, int>{};
    var skipped = 0;

    await _db.transaction((txn) async {
      // 3a. 清空（按 kImportTablesInOrder 的倒序删，避免外键报错）
      for (final table in kImportTablesInOrder.reversed) {
        await txn.delete(table);
      }
      // 家庭设置也清，但留下 PIN 与 schema_version。
      await txn.delete(
        'app_settings',
        where: 'key <> ? AND key <> ?',
        whereArgs: <Object?>[kParentPinKey, 'schema_version'],
      );

      // 3b. 写入（按依赖顺序）
      Future<void> writeTable(String table) async {
        final rows = rowsByTable[table];
        if (rows == null || rows.isEmpty) return;
        var okCount = 0;
        for (final row in rows) {
          try {
            await txn.insert(
              table,
              row,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            okCount++;
          } catch (e) {
            // 外键找不到 / 列不存在 —— 跳过这一行，不拖垮整份导入。
            skipped++;
            if (warnings.length < 20) {
              warnings.add('$table 跳过一行：${_shortError(e)}');
            }
          }
        }
        if (okCount > 0) restored[table] = okCount;
      }

      // profiles 与 profile_settings 必须先写（其它表都引用 profile_id）
      await writeTable('profiles');
      await writeTable('profile_settings');

      for (final row in settingRows) {
        await txn.insert(
          'app_settings',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (settingRows.isNotEmpty) restored['app_settings'] = settingRows.length;

      // 其余表按 kImportTablesInOrder（已排除 profiles / profile_settings）
      for (final table in kImportTablesInOrder) {
        if (table == 'profiles' || table == 'profile_settings') continue;
        await writeTable(table);
      }
    });

    return ImportDataResult(
      profiles: restored['profiles'] ?? 0,
      restored: restored,
      skipped: skipped,
      warnings: warnings,
    );
  }

  String _shortError(Object e) {
    final s = e.toString();
    return s.length > 120 ? '${s.substring(0, 120)}…' : s;
  }

  /// 级别号归一化：缺失落到 1，越界钳到 1–24（与 schema 的级别范围一致）。
  int _levelOr1(Object? value) {
    final n = toInt(value);
    if (n < 1) return 1;
    if (n > 24) return 24;
    return n;
  }

  /// 概览外壳（家长首页顶上那几个数字）。
  ///
  /// 单机只有一个家庭，`parentCount` 恒为 1（没有用户表）。
  /// 每个孩子的 `plan` / `quota` / `wordsDue` 由调用方（AppState）
  /// 用已有的本地方法拼，这里只负责「有哪些孩子」。
  Future<Map<String, dynamic>> familyOverviewShell() async {
    final rows = await _db.query(
      'profiles',
      where: 'archived = 0',
      orderBy: 'created_at',
    );
    final date = logicalDate();
    final plans = PlanRepo(_db);

    // 概览页（ParentOverviewScreen）读的是 _data['items']，每项需要
    // {profile, quota, plan, week, lastActivity}。之前这里只给了 'profiles'，
    // 导致「加了孩子却仍显示空态」——这是真实 bug，补齐 items。
    // 两个页面吃两种形状：
    //  * ParentOverviewScreen → items（{profile,quota,plan,week,lastActivity}）
    //  * FamilyHomeScreen     → children（{profile含levelCode,plan,quotaExhausted,remainingVideoMin}）
    // 两者都从同一批孩子算，这里一次算完都给。
    final items = <Map<String, dynamic>>[];
    final children = <Map<String, dynamic>>[];
    var weekVideoMin = 0.0;
    var weekAudioMin = 0.0;

    final levelRows = await _db.query('levels', columns: ['id', 'code']);
    final levelCodeById = <int, String>{
      for (final r in levelRows) toInt(r['id']): (r['code'] as String?) ?? '',
    };

    for (final row in rows) {
      final pub = _publicProfile(row);
      final pid = (row['id'] as String?) ?? '';
      final levelCode = levelCodeById[toInt(row['current_level_id'])] ?? '';

      Map<String, dynamic> quota = <String, dynamic>{};
      Map<String, dynamic> plan = <String, dynamic>{};
      final streak = await _streakFor(pid, date);
      Map<String, dynamic>? lastActivity;
      try {
        quota = Map<String, dynamic>.from(await plans.homeQuota(pid));
      } catch (_) {}
      try {
        final p = await plans.todayPlan(pid, date);
        if (p != null) plan = Map<String, dynamic>.from(p);
      } catch (_) {}
      try {
        final hist = await plans.history(pid, limit: 1);
        if (hist.isNotEmpty) lastActivity = Map<String, dynamic>.from(hist.first as Map);
      } catch (_) {}

      final videoQ = quota['video'] is Map
          ? Map<String, dynamic>.from(quota['video'] as Map)
          : <String, dynamic>{};
      final audioQ = quota['audio'] is Map
          ? Map<String, dynamic>.from(quota['audio'] as Map)
          : <String, dynamic>{};
      final videoRemaining = toInt(videoQ['remainingMin']);
      final videoUnlimited = videoQ['unlimited'] == true;
      final exhausted = !videoUnlimited && videoRemaining <= 0;
      weekVideoMin += toInt(videoQ['usedMin']).toDouble();
      weekAudioMin += toInt(audioQ['usedMin']).toDouble();

      items.add(<String, dynamic>{
        'profile': pub,
        'quota': quota,
        'plan': plan,
        'week': <String, dynamic>{'streak': streak},
        'lastActivity': lastActivity,
      });

      children.add(<String, dynamic>{
        'profile': <String, dynamic>{...pub, 'levelCode': levelCode},
        'plan': plan,
        'quotaExhausted': exhausted,
        'remainingVideoMin': videoUnlimited ? -1 : videoRemaining,
        'streak': streak,
      });
    }

    final completedDays = await _completedDaysThisWeek(
      rows.map((r) => r['id'] as String).toList(),
      date,
    );

    return <String, dynamic>{
      'date': date,
      'parentCount': 1,
      'childCount': rows.length,
      'family': <String, dynamic>{'name': '我的家'},
      'alerts': const <Object?>[],
      'week': <String, dynamic>{
        'videoMin': weekVideoMin.round(),
        'audioMin': weekAudioMin.round(),
        'completedDays': completedDays,
      },
      'profiles': rows.map(_publicProfile).toList(growable: false),
      'items': items,
      'children': children,
    };
  }

  /// 本周（截至今天往前 7 天）有多少天有孩子完成了计划。
  Future<int> _completedDaysThisWeek(List<String> profileIds, String today) async {
    if (profileIds.isEmpty) return 0;
    final end = DateTime.tryParse(today);
    if (end == null) return 0;
    final start = end.subtract(const Duration(days: 6));
    String d(DateTime x) =>
        '${x.year}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
    final placeholders = List<String>.filled(profileIds.length, '?').join(', ');
    final rows = await _db.rawQuery(
      'SELECT DISTINCT plan_date FROM daily_plans '
      "WHERE status = 'completed' AND plan_date >= ? AND plan_date <= ? "
      'AND profile_id IN ($placeholders)',
      <Object?>[d(start), d(end), ...profileIds],
    );
    return rows.length;
  }

  /// 连续完成天数（对齐 `RepoReport._streakFor` 的语义：今天还没完成不清零）。
  ///
  /// 直接查 `daily_plans` 取所有 `status = 'completed'` 的日期集合，
  /// 从今天（若未完成则从昨天）往前逐日数，命中不在集合里即停。
  Future<int> _streakFor(String profileId, String today) async {
    final rows = await _db.query(
      'daily_plans',
      columns: <String>['plan_date'],
      where: "profile_id = ? AND status = 'completed'",
      whereArgs: <Object?>[profileId],
    );
    if (rows.isEmpty) return 0;
    final done = <String>{for (final r in rows) r['plan_date'] as String};
    var cursor = today;
    // 今天还没完成不清零：从昨天开始数。
    if (!done.contains(cursor)) cursor = addDays(cursor, -1);
    var streak = 0;
    for (var i = 0; i < 400; i++) {
      if (!done.contains(cursor)) break;
      streak++;
      cursor = addDays(cursor, -1);
    }
    return streak;
  }

  /* ================================================================== */
  /* 内部                                                                */
  /* ================================================================== */

  Future<Map<String, String>> _readAll(String table) async {
    final rows = await _db.query(table, columns: <String>['key', 'value']);
    return <String, String>{
      for (final r in rows) r['key'] as String: r['value'] as String? ?? '',
    };
  }

  Future<void> _putSetting(String key, String value) =>
      _putSettingTxn(_db, key, value);

  Future<void> _putSettingTxn(DatabaseExecutor db, String key, String value) {
    return db.insert(
      'app_settings',
      <String, Object?>{'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// `profiles` 行 → 后端 `publicProfile()` 的形状。
  Map<String, dynamic> _publicProfile(Map<String, Object?> p) {
    return <String, dynamic>{
      'id': p['id'],
      'name': p['name'],
      'avatar': p['avatar'] ?? '🌱',
      'color': p['color'] ?? '#F4A261',
      'birthDate': p['birth_date'],
      'currentLevelId': toInt(p['current_level_id']),
      'stars': toInt(p['stars']),
      'createdAt': p['created_at'],
    };
  }

  Future<Map<String, dynamic>> _publicProfileById(String profileId) async {
    final rows = await _db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    return _publicProfile(rows.first);
  }

  List<Object?> _decodeList(Object? raw) {
    if (raw == null) return const <Object?>[];
    try {
      final decoded = jsonDecode(raw as String);
      return decoded is List ? decoded : const <Object?>[];
    } catch (_) {
      return const <Object?>[];
    }
  }

  String? _trim(Object? value, int max) {
    final text = (value ?? '').toString().trim();
    if (text.isEmpty) return null;
    return text.length > max ? text.substring(0, max) : text;
  }
}
