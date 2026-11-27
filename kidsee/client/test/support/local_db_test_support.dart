import 'package:kidsee/local/local_app.dart';
import 'package:kidsee/local/local_resources.dart';
import 'package:kidsee/local/local_time.dart';
import 'package:kidsee/local/schema.dart';
import 'package:kidsee/local/seed_skeleton.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Widget 测试用的内存本地库。
///
/// 单机模式下首页 / 词句库 / 探索 / 内容库 / 成长小屋都直接读 SQLite，
/// 而测试环境没有 sqflite 平台插件，所以每个测试都要先：
///
/// ```dart
/// setUp(() async {
///   db = await openTestLocalDb();
/// });
/// tearDown(() async {
///   await closeTestLocalDb(db);
/// });
/// ```
///
/// 这样 [LocalApp.instance] 会拿到这份内存库，页面能正常渲染（空库状态）。
Future<Database> openTestLocalDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final db = await databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: kSchemaVersion,
      onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
      onCreate: (d, v) async {
        for (final sql in kCreateStatements) {
          await d.execute(sql);
        }
        // 骨架数据：P1–P24、徽章、扭蛋池 —— 软件内置，测试也要有。
        await seedSkeleton(d);
      },
    ),
  );

  // 单机模式下页面直接 `LocalApp.instance()`，这里把内存库挂上去。
  // 注意：不走 `LocalResources.instance()`，那会去开真实数据库文件。
  LocalApp.useDatabaseForTest(db);
  return db;
}

/// 关库并清掉单例，避免下一个测试复用上一份数据。
Future<void> closeTestLocalDb(Database db) async {
  await LocalApp.reset();
  LocalResources.resetForTest(null);
  await db.close();
}

/// 往测试库里插一个孩子（首页 / 成长页需要 activeProfile）。
Future<void> seedTestProfile(
  Database db, {
  String id = 'child_duoduo',
  String name = '朵朵',
  int levelId = 5,
}) async {
  final now = nowIso();
  await db.insert(
    'profiles',
    <String, Object?>{
      'id': id,
      'name': name,
      'avatar': '🌼',
      'color': '#F4A261',
      'current_level_id': levelId,
      'stars': 12,
      'created_at': now,
      'updated_at': now,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  // 禁播时段设成零长度（不限），避免测试受运行时刻影响（夜间默认禁播）。
  for (final key in ['quiet_start', 'quiet_end']) {
    await db.insert(
      'profile_settings',
      <String, Object?>{'profile_id': id, 'key': key, 'value': '00:00'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

/// 往测试库里插一部内容 + 一集（内容库 / 播放页用）。
Future<void> seedTestContent(
  Database db, {
  String contentId = 'cnt_demo',
  String episodeId = 'ep_demo_1',
  int levelId = 5,
  String type = 'video',
}) async {
  final now = nowIso();
  await db.insert(
    'contents',
    <String, Object?>{
      'id': contentId,
      'type': type,
      'title': '蓝鸟学飞',
      'subtitle': '第 1 阶',
      'cover_url': '',
      'level_id': levelId,
      'content_role': 'core',
      'language': 'en',
      'category': '动画',
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  await db.insert(
    'episodes',
    <String, Object?>{
      'id': episodeId,
      'content_id': contentId,
      'title': '风里的方向',
      'episode_no': 1,
      'duration_sec': 120,
      'media_url': 'v/1.mp4',
      'sort': 1,
      'status': 'active',
      'created_at': now,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

/// 往测试库里插几个词（词句库 / 单词游戏用）。
Future<void> seedTestWords(Database db, {int levelId = 5, int count = 6}) async {
  const texts = ['apple', 'banana', 'cat', 'dog', 'egg', 'fish'];
  final now = nowIso();
  for (var i = 0; i < count && i < texts.length; i++) {
    final id = 'w_$i';
    await db.insert(
      'words',
      <String, Object?>{
        'id': id,
        'kind': 'word',
        'text': texts[i],
        'meaning': '${texts[i]} 的意思',
        'level_id': levelId,
        'category': i.isEven ? '核心' : '生活',
        'status': 'active',
        'created_at': now,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await db.insert(
      'word_levels',
      <String, Object?>{'word_id': id, 'level_id': levelId},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
