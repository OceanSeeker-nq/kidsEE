import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'schema.dart';
import 'seed_skeleton.dart';

/// 单机版本的本地数据库。
///
/// 与 `server/src/db.js` 的 `initializeDatabase()` 等价，但：
///   - 不做内容 seed（软件是空架子）
///   - 只 seed 骨架：levels / badges / decorations
///
/// 用法：
///   final db = await LocalDb.open();
///   final rows = await db.query('contents');
class LocalDb {
  LocalDb._(this._db);

  final Database _db;

  Database get raw => _db;

  static LocalDb? _instance;
  static Future<LocalDb>? _opening;

  /// 单例。并发调用安全（共用同一个 Future）。
  static Future<LocalDb> open() {
    if (_instance != null) return Future.value(_instance);
    return _opening ??= _doOpen().then((v) {
      _instance = v;
      _opening = null;
      return v;
    });
  }

  static Future<LocalDb> _doOpen() async {
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'kidsee.db');

    // 重试：sqflite 在 Android 上同一时刻只允许一个库做 onCreate 事务。
    // `flutter_cache_manager`（图片缓存）可能同时也在初始化。
    // 遇到 SQLITE_BUSY 就等一下重试，而不是直接失败。
    const maxAttempts = 6;
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await _openAt(path);
      } catch (e) {
        lastError = e;
        final msg = e.toString();
        final busy = msg.contains('locked') || msg.contains('SQLITE_BUSY');
        if (!busy || attempt == maxAttempts) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 120 * attempt));
      }
    }
    throw lastError!;
  }

  static Future<LocalDb> _openAt(String path) async {
    final db = await openDatabase(
      path,
      version: kSchemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        final batch = db.batch();
        for (final sql in kCreateStatements) {
          batch.execute(sql);
        }
        await batch.commit(noResult: true);
        // 骨架数据（P1–P24、徽章、扭蛋池）
        await seedSkeleton(db);
        await db.insert('app_settings', {
          'key': 'schema_version',
          'value': '$version',
        });
      },
      onUpgrade: (db, from, to) async {
        for (var v = from + 1; v <= to; v++) {
          final steps = kMigrations[v];
          if (steps == null) continue;
          for (final sql in steps) {
            await db.execute(sql);
          }
        }
      },
    );

    // 不论 debug/release 都输出一行，便于在真机上确认本地库真的可用。
    // （用 print 而非 debugPrint：后者在 release 会被剥掉）
    try {
      final n = (await db.rawQuery('SELECT COUNT(1) AS n FROM levels')).first['n'];
      final c = (await db.rawQuery('SELECT COUNT(1) AS n FROM contents')).first['n'];
      // ignore: avoid_print
      print('[local] DB ready: levels=$n contents=$c path=$path');
    } catch (_) {}

    return LocalDb._(db);
  }

  /// 关闭（测试用）。
  static Future<void> close() async {
    await _instance?._db.close();
    _instance = null;
    _opening = null;
  }

  /// 完全重置数据库（家长「重装软件」的等价操作）。
  static Future<LocalDb> reset() async {
    await close();
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'kidsee.db');
    try {
      await deleteDatabase(path);
    } catch (_) {}
    return open();
  }

  /* ---------------- 便捷查询 ---------------- */

  Future<int> count(String table, {String? where, List<Object?>? args}) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(1) AS n FROM "$table"${where == null ? '' : ' WHERE $where'}',
      args,
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// 资源库概况（对应后端 `/admin/resources/overview`）。
  Future<Map<String, int>> resourceOverview() async {
    final contents = await count('contents', where: "status = 'active'");
    final episodes = await count('episodes', where: "status = 'active'");
    final words = await count('words', where: "status = 'active'");
    final withMedia = await count(
      'episodes',
      where: "status = 'active' AND media_url IS NOT NULL AND media_url <> ''",
    );
    final withSubtitle = await count('episode_subtitles');
    final sources = await count('resource_sources', where: "status = 'active'");
    return {
      'contents': contents,
      'episodes': episodes,
      'words': words,
      'withMedia': withMedia,
      'withSubtitle': withSubtitle,
      'sources': sources,
    };
  }
}
