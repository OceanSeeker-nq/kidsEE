/// 单机版数据层的**聚合入口**。
///
/// 页面不再直接摸 `LocalDb` / 各个 Repo，而是：
///
/// ```dart
/// final data = await LocalApp.instance();
/// final plan = await data.plans.todayPlan(profileId, date);
/// final words = await data.words.list(profileId: profileId, levelId: 5);
/// ```
///
/// 除了把五个 Repo 组装起来，这里还负责**返回值适配**：
/// 本地 Repo 返回的是 `Map<String, Object?>`（键名与后端 JSON 一致），
/// 而页面之前用的是 `HomeData` / `PlanTask` / `ContentItem` / `WordItem`
/// 这些模型类。适配统一放在这个文件里，页面侧只改数据来源、不改类型。
///
/// 与后端的差异会在这里「补齐成后端形状」，让页面代码一行都不用动：
///   * 后端 `/contents` 返回 `hasMore`、`/words` 也算 `hasMore`，
///     本地按 `offset + 取到条数 < 总数` 推算。
///   * 后端 `/contents` 会带上 `favorite` / `viewCount` / `form` /
///     `audioScene` / `seasons`，本地 schema 没有对应表，
///     这里给「安全的默认值」，UI 侧照常渲染。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../models.dart' as models;
import 'local_db.dart';
import 'local_resources.dart';
import 'local_time.dart';
import 'repo_challenges.dart';
import 'repo_collections.dart';
import 'repo_content.dart';
import 'repo_courses.dart';
import 'repo_dubbing.dart';
import 'repo_favorites.dart';
import 'repo_growth.dart';
import 'repo_media.dart';
import 'repo_placement.dart';
import 'repo_plan.dart';
import 'repo_playlists.dart';
import 'repo_report.dart';
import 'repo_settings.dart';
import 'repo_speaking.dart';
import 'repo_words.dart';
import 'word_logic.dart' as local_words;

/// 单机版的播放拒绝异常。
///
/// 结构与 [ApiException] 保持一致的子集（`code` / `message` / `data`），
/// 播放页直接用 `e.code == 'QUOTA_EXHAUSTED'` 这类判断，两种模式通用。
///
/// 对应后端的 403/409 响应，只是不走网络，所以 `statusCode` 固定为 0。
class LocalPlayException implements Exception {
  LocalPlayException(this.code, this.message, [this.data]);

  final String code;
  final String message;
  final Map<String, dynamic>? data;

  @override
  String toString() => message;
}

/// 聚合后的本地数据层。所有页面的单机数据都从这里进。
class LocalApp {
  LocalApp._({
    required this.db,
    required this.words,
    required this.contents,
    required this.growth,
    required this.plans,
    required this.resources,
    required this.speaking,
    required this.placement,
    required this.report,
    required this.favorites,
    required this.collections,
    required this.playlists,
    required this.dubbing,
    required this.media,
    required this.challenges,
    required this.courses,
    required this.settings,
  });

  /// 原始连接（留给还没抽象成 Repo 的一次性查询，例如级别表）。
  final Database db;

  /// 词句库 + 间隔重复复习。
  final WordRepo words;

  /// 内容库（视频 / 音频 / 剧集 / 字幕 / 官方排课）。
  final ContentRepo contents;

  /// 成长小屋（树等级 / 成长币 / 徽章 / 扭蛋装饰）。
  final GrowthRepo growth;

  /// 每日计划 + 播放配额 + 时长累计。
  final PlanRepo plans;

  /// 资源库导入/同步（已经接入，页面直接用 `LocalResources.instance()`）。
  final LocalResources resources;

  /// 跟读录音 + 规则打分。
  final SpeakingRepo speaking;

  /// 入门测级（题库 + 阶梯评分 + 历史）。
  final PlacementRepo placement;

  /// 学习报告（启蒙维度 / 日周月报 / 趋势）。
  final ReportRepo report;

  /// 内容收藏 + 播放历史。
  final FavoritesRepo favorites;

  /// 主题合集（含家长端增删改）。
  final CollectionsRepo collections;

  /// 播单（含家长端增删改）。
  final PlaylistsRepo playlists;

  /// 剧情配音作品。
  final DubbingRepo dubbing;

  /// 剧集多版本媒体（多音轨 / 清晰度 / 线路）。
  final MediaRepo media;

  /// 晋级挑战（达阈值触发 + 家长确认升级）。
  final ChallengesRepo challenges;

  /// 课包（步骤 + 顺序解锁 + 课包进度）。
  final CoursesRepo courses;

  /// 家长端设置 / 档案管理 / 禁看 / 模板 / 导出 / 家长 PIN。
  final SettingsRepo settings;

  static LocalApp? _instance;
  static Future<LocalApp>? _opening;

  /// 单例。并发调用安全（共用同一个 Future）。
  static Future<LocalApp> instance() {
    if (_instance != null) return Future.value(_instance);
    return _opening ??= _build().then((v) {
      _instance = v;
      _opening = null;
      return v;
    });
  }

  static Future<LocalApp> _build() async {
    final db = await LocalDb.open();
    final raw = db.raw;
    return LocalApp._(
      db: raw,
      words: WordRepo(raw),
      contents: ContentRepo(raw),
      growth: GrowthRepo(raw),
      plans: PlanRepo(raw),
      resources: await LocalResources.instance(),
      speaking: SpeakingRepo(raw),
      placement: PlacementRepo(raw),
      report: ReportRepo(raw),
      favorites: FavoritesRepo(raw),
      collections: CollectionsRepo(raw),
      playlists: PlaylistsRepo(raw),
      dubbing: DubbingRepo(raw),
      media: MediaRepo(raw),
      challenges: ChallengesRepo(raw),
      courses: CoursesRepo(raw),
      settings: SettingsRepo(raw),
    );
  }

  /// 重置单例（测试 / 家长「重装软件」时用）。
  static Future<void> reset() async {
    _instance = null;
    _opening = null;
  }

  /// 测试专用：把单例直接挂到一个外部拿到的数据库上。
  ///
  /// 页面（首页 / 词句库 / 探索 / 内容库 …）都是直接调 [instance] 的，
  /// 没有注入口，所以 widget 测试里必须用这个把内存库塞进去，
  /// 否则会去开平台数据库（测试环境没有 sqflite 插件，直接报错）。
  ///
  /// 注意这里 **不** 调 [LocalResources.instance]：那会去开真实数据库文件，
  /// 测试环境没有 path_provider 插件。资源库自己有自己的测试注入点
  /// （`LocalResources.resetForTest`）。
  ///
  /// 只应该在 `setUp` 里调用；生产代码永远走 [instance]。
  ///
  /// 不加 `@visibleForTesting`：那会让 `LocalResources.testInstance` 的
  /// 跨库调用被 lint 拦下来（它只能在定义库里用），得不偿失。
  static LocalApp useDatabaseForTest(Database database) {
    final app = LocalApp._(
      db: database,
      words: WordRepo(database),
      contents: ContentRepo(database),
      growth: GrowthRepo(database),
      plans: PlanRepo(database),
      // 测试里资源库不会用到，给一个指向同一个内存库的实例。
      resources: _testResources(database),
      speaking: SpeakingRepo(database),
      placement: PlacementRepo(database),
      report: ReportRepo(database),
      favorites: FavoritesRepo(database),
      collections: CollectionsRepo(database),
      playlists: PlaylistsRepo(database),
      dubbing: DubbingRepo(database),
      media: MediaRepo(database),
      challenges: ChallengesRepo(database),
      courses: CoursesRepo(database),
      settings: SettingsRepo(database),
    );
    _instance = app;
    _opening = null;
    return app;
  }

  /// 给测试用的 [LocalResources]（直接绑到内存库，不碰文件系统）。
  static LocalResources _testResources(Database database) =>
      LocalResources.testInstance(database);

  /* ================================================================== */
  /* 级别（软件内置骨架：P1–P24）                                        */
  /* ================================================================== */

  /// 全部级别，按 `sort` 升序。返回模型对象，直接对应后端 `/api/levels`。
  Future<List<models.Level>> levels() async {
    final rows = await db.query('levels', orderBy: 'sort, id');
    return rows.map(_toLevel).toList(growable: false);
  }

  /// 单个级别（不存在返回 null）。
  Future<models.Level?> level(int levelId) async {
    final rows = await db.query(
      'levels',
      where: 'id = ?',
      whereArgs: <Object?>[levelId],
      limit: 1,
    );
    return rows.isEmpty ? null : _toLevel(rows.first);
  }

  /* ================================================================== */
  /* 内容库（适配成后端 /api/contents 的形状）                            */
  /* ================================================================== */

  /// 内容列表。
  ///
  /// [form] / [audioScene] / [favorite] 在单机 schema 里没有对应列，
  /// 用下面的回退规则近似（与后端演示数据的行为一致）：
  ///   * `form = series`   → 剧情动画（video 且非电影）
  ///   * `form = film`     → 电影（分类 / 标题里带「电影 / 影」的内容标记）
  ///   * `form = audio_album` → 全部音频
  ///   * `form = nursery`  → 分类里带「儿歌」的音频
  ///   * 其他 form         → 不加条件
  ///   * `favorite = true` → 本地没有内容收藏表，返回空（UI 显示空态）
  ///   * `audioScene`      → 本地没有场景列，不加条件
  Future<Map<String, dynamic>> contentList({
    String? profileId,
    String? type,
    int? levelId,
    String? form,
    String? audioScene,
    String? category,
    String? q,
    bool favorite = false,
    int limit = 24,
    int offset = 0,
  }) async {
    // 按收藏筛选：从 favorites 表取该孩子收藏的 contentId 集合，
    // 再叠到下面的内容筛选上（之前这里直接返回空，导致「我的收藏」永远空）。
    Set<String>? favIds;
    if (favorite) {
      if (profileId == null) {
        return <String, dynamic>{'items': const <Object?>[], 'hasMore': false};
      }
      final favItems = await favorites.list(profileId);
      favIds = <String>{
        for (final f in favItems) (f['id'] ?? '').toString(),
      };
      if (favIds.isEmpty) {
        return <String, dynamic>{'items': const <Object?>[], 'hasMore': false};
      }
    }

    var effectiveType = type;
    String? effectiveCategory = category;
    switch (form ?? '') {
      case 'series':
        effectiveType ??= 'video';
        break;
      case 'film':
        effectiveType = 'video';
        break;
      case 'audio_album':
        effectiveType = 'audio';
        break;
      case 'nursery':
        effectiveType = 'audio';
        effectiveCategory ??= '儿歌';
        break;
      default:
        break;
    }

    // 多取一条用来判断 hasMore（本地没有服务端的总数）。
    // 多取一条用来判断 hasMore（本地没有服务端的总数）。
    // 收藏筛选时需要在内存里再过滤，于是 SQL 层一次拉多一点，避免漏掉。
    final rows = await contents.list(
      levelId: levelId,
      type: effectiveType,
      category: effectiveCategory,
      q: q,
      limit: favIds != null ? 500 : limit + 1,
      offset: favIds != null ? 0 : offset,
    );

    var picked = rows;
    if (form == 'film') {
      picked = rows.where(_looksLikeFilm).toList(growable: false);
    } else if (form == 'series') {
      picked = rows.where((r) => !_looksLikeFilm(r)).toList(growable: false);
    }
    // 收藏筛选：只留 favorites 表里存在的 contentId。
    if (favIds != null) {
      picked = picked.where((r) => favIds!.contains((r['id'] ?? '').toString())).toList(growable: false);
    }

    final hasMore = picked.length > limit;
    if (hasMore) picked = picked.sublist(0, limit);

    return <String, dynamic>{
      'items': picked.map((r) => _decorateSummary(r, form: form)).toList(growable: false),
      'hasMore': hasMore,
    };
  }

  /// 内容详情（含剧集）。
  Future<Map<String, dynamic>?> contentDetail(String contentId, {String? profileId}) async {
    final detail = await contents.get(contentId);
    if (detail == null) return null;

    // 补上剧集列表类型（本地是 List<Map<String, Object?>>，
    // 模型层能接受，但这里是 Map<String, dynamic> 的深拷贝更稳）。
    final episodes = (detail['episodes'] as List<Object?>? ?? const <Object?>[])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList(growable: false);

    final result = Map<String, dynamic>.from(detail);
    result['episodes'] = episodes;
    return _decorateSummary(result, form: null);
  }

  /// 分类清单（对齐后端 `/api/categories` 的 `items` 形状）。
  Future<Map<String, dynamic>> categories() async {
    final rows = await db.rawQuery(
      '''
      SELECT category, type, COUNT(1) AS n FROM contents
      WHERE status = 'active' AND category <> ''
      GROUP BY category, type
      ORDER BY type, category
      ''',
    );
    return <String, dynamic>{
      'items': rows
          .map(
            (r) => <String, dynamic>{
              'category': r['category'],
              'type': r['type'],
              'count': toInt(r['n']),
            },
          )
          .toList(growable: false),
    };
  }

  /// 类型计数，如 `{'video': 12, 'audio': 30}`（首页入口显示数量用）。
  Future<Map<String, int>> contentCountByType() => contents.countByType();

  /* ================================================================== */
  /* 管理端：内容 / 剧集 / 字幕（家长中心）                                */
  /* ================================================================== */

  /// 管理端内容列表。返回 `{overview, items}`（对齐 `/admin/contents`）。
  Future<Map<String, dynamic>> adminContents({
    String? q,
    String? status,
    String? type,
  }) =>
      contents.adminList(q: q, status: status, type: type);

  /// 管理端内容详情。返回 `{'content': {...}}`；不存在抛 [LocalPlayException]。
  Future<Map<String, dynamic>> adminContentDetail(String contentId) async {
    final data = await contents.adminDetail(contentId);
    if (data == null) {
      throw LocalPlayException('NOT_FOUND', '这个内容不在了');
    }
    return data;
  }

  /// 新建内容。返回 `{'content': {...}}`。
  Future<Map<String, dynamic>> createContent(Map<String, dynamic> body) =>
      contents.createContent(body);

  /// 修改内容。不存在抛 [LocalPlayException]。
  Future<Map<String, dynamic>> updateContent(
    String contentId,
    Map<String, dynamic> body,
  ) async {
    final data = await contents.updateContent(contentId, body);
    if (data == null) {
      throw LocalPlayException('NOT_FOUND', '这个内容不在了');
    }
    return data;
  }

  /// 下架内容（连同剧集）。
  Future<void> archiveContent(String contentId) => contents.archiveContent(contentId);

  /// 修改剧集。不存在抛 [LocalPlayException]。
  Future<Map<String, dynamic>> updateEpisode(
    String episodeId,
    Map<String, dynamic> body,
  ) async {
    final data = await contents.updateEpisode(episodeId, body);
    if (data == null) {
      throw LocalPlayException('NOT_FOUND', '这个节目不在了');
    }
    return data;
  }

  /// 下架剧集。
  Future<void> archiveEpisode(String episodeId) => contents.archiveEpisode(episodeId);

  /// 新增一集外链（或已落盘路径）的节目。
  Future<Map<String, dynamic>> addEpisode(
    String contentId, {
    required String title,
    required String mediaUrl,
    required int durationSec,
    int? episodeNo,
    String coverUrl = '',
    int? introEndSec,
    int? outroStartSec,
  }) =>
      contents.addEpisode(
        contentId,
        title: title,
        mediaUrl: mediaUrl,
        durationSec: durationSec,
        episodeNo: episodeNo,
        coverUrl: coverUrl,
        introEndSec: introEndSec,
        outroStartSec: outroStartSec,
      );

  /// 新增一条字幕轨。返回 `{'subtitles': [...]}`（最新的全量列表）。
  Future<Map<String, dynamic>> addSubtitle(
    String episodeId, {
    required String url,
    String lang = 'zh',
    String label = '',
    bool isDefault = false,
  }) =>
      contents.addSubtitle(
        episodeId,
        url: url,
        lang: lang,
        label: label,
        isDefault: isDefault,
      );

  /// 删除字幕轨。返回 `{'subtitles': [...]}`。
  Future<Map<String, dynamic>> deleteSubtitle(String subtitleId) =>
      contents.deleteSubtitle(subtitleId);

  /// 写文件到本地媒体目录，返回可直接播放的绝对路径。
  Future<String> saveMediaBytes(String filename, List<int> bytes) =>
      contents.saveBytes(filename, bytes);

  /* ================================================================== */
  /* 词句库（适配成后端 /api/words 的形状）                               */
  /* ================================================================== */

  /// 单词列表。返回 `{items, hasMore}`，与后端一致。
  ///
  /// [levelMax] 是「级别上限」（只取 `level_id <= levelMax` 的词），
  /// 与后端 `/api/words?levelMax=` 语义相同；本地实现是在内存里再过滤一层。
  Future<Map<String, dynamic>> wordList({
    required String profileId,
    int? levelId,
    int? levelMax,
    String? q,
    bool favorite = false,
    bool due = false,
    int limit = 40,
    int offset = 0,
  }) async {
    final rows = await words.list(
      levelId: levelId,
      q: q,
      favoriteOnly: favorite,
      dueOnly: due,
      profileId: profileId,
      limit: limit + 1,
      offset: offset,
    );

    var picked = rows;
    if (levelMax != null) {
      picked = rows.where((w) => w.levelId <= levelMax).toList(growable: false);
    }
    final hasMore = picked.length > limit;
    if (hasMore) picked = picked.sublist(0, limit);

    return <String, dynamic>{
      'items': picked.map(_toWordJson).toList(growable: false),
      'hasMore': hasMore,
    };
  }

  /// 管理端词表（对齐后端 `GET /admin/words`）。
  ///
  /// 返回后端 JSON 形状（`{items: [...]}`），`WordItem` 是本地模型，
  /// 这里用 [_toWordJson] 转成页面熟悉的 camelCase map。
  Future<Map<String, dynamic>> adminWordList({
    String status = 'active',
    int? levelId,
    String? kind,
    String? q,
    int limit = 500,
  }) async {
    final rows = await words.adminList(
      status: status,
      levelId: levelId,
      kind: kind,
      q: q,
      limit: limit,
    );
    return <String, dynamic>{
      'items': rows.map(_toWordJson).toList(growable: false),
    };
  }

  /// 新建词（家长端）。
  Future<Map<String, dynamic>> createWord(Map<String, dynamic> body) async =>
      _toWordJson(await words.create(body));

  /// 改词（家长端）。不存在返回 null。
  Future<Map<String, dynamic>?> updateWord(String wordId, Map<String, dynamic> body) async {
    final item = await words.update(wordId, body);
    return item == null ? null : _toWordJson(item);
  }

  /// 归档词（家长端）。
  Future<void> archiveWord(String wordId) => words.archive(wordId);

  /// 单个词（含进度 / 收藏）。不存在返回 null。
  Future<Map<String, dynamic>?> wordDetail(String profileId, String wordId) async {
    final item = await words.get(wordId, profileId: profileId);
    return item == null ? null : _toWordJson(item);
  }

  /// 单词统计。
  Future<Map<String, dynamic>> wordStats(String profileId, int levelMax) async {
    final s = await words.stats(profileId, levelMax);
    return s.toJson().cast<String, dynamic>();
  }

  /// 今日收获。
  Future<Map<String, dynamic>> wordHarvest(String profileId) async {
    final items = await words.todayHarvest(profileId, todayString());
    return <String, dynamic>{
      'items': items.map(_toWordJson).toList(growable: false),
    };
  }

  /// 词库分类（按词数倒序）。
  Future<List<String>> wordCategories() => words.categories();

  /// 记录一次答对 / 答错，推进间隔重复。
  Future<Map<String, dynamic>> reviewWord(
    String profileId,
    String wordId, {
    required bool correct,
  }) async {
    final result = await words.review(
      profileId: profileId,
      wordId: wordId,
      correct: correct,
    );
    return result.toJson().cast<String, dynamic>();
  }

  /// 设置 / 取消词卡收藏。
  Future<void> favoriteWord(
    String profileId,
    String wordId, {
    required bool favorite,
  }) =>
      words.setFavorite(profileId, wordId, favorite);

  /* ================================================================== */
  /* 播放历史 / 收藏                                                     */
  /* ================================================================== */

  /// 最近播放（对齐后端 `/api/profiles/:id/history` 的 `items`）。
  Future<Map<String, dynamic>> history(String profileId, {int limit = 40}) async {
    final items = await plans.history(profileId, limit: limit);
    return <String, dynamic>{
      'items': items.map((e) => Map<String, dynamic>.from(e)).toList(growable: false),
    };
  }

  /// 删除单条播放历史。
  Future<void> deleteHistoryItem(String profileId, String episodeId) =>
      plans.deleteHistory(profileId, episodeId);

  /// 清空全部播放历史。
  Future<void> clearHistory(String profileId) => plans.clearHistory(profileId);

  /// 收藏的内容。走本地 `favorites` 表（见 [FavoritesRepo]）。
  /// （词卡收藏是另一套 `word_favorites` 表，见 [favoriteWord]。）
  Future<Map<String, dynamic>> favoriteContents(String profileId) async {
    final items = await favorites.list(profileId);
    return <String, dynamic>{
      'items': items.map((e) => Map<String, dynamic>.from(e)).toList(growable: false),
    };
  }

  /// 收藏 / 取消收藏一条内容。
  Future<bool> setFavoriteContent(String profileId, String contentId, bool favorite) =>
      favorite ? favorites.add(profileId, contentId) : favorites.remove(profileId, contentId);

  /* ================================================================== */
  /* 今日计划 / 播放                                                     */
  /* ================================================================== */

  /// 今天的计划；没有就生成一份（对齐后端 `/api/profiles/:id/home` 里
  /// 的 `ensurePlan`）。
  Future<Map<String, dynamic>> todayPlan(int levelId, String profileId, String date) async {
    final raw = await plans.ensurePlan(profileId, date, levelId);
    return Map<String, dynamic>.from(raw);
  }

  /// 读取某天已有的计划（不会凭空生成）。没有返回 null。
  Future<Map<String, dynamic>?> planOf(String profileId, String date) async {
    final raw = await plans.todayPlan(profileId, date);
    return raw == null ? null : Map<String, dynamic>.from(raw);
  }

  /// 播放前检查（配额 / 禁播时段 / 必做任务）。
  Future<Map<String, dynamic>> checkPlayback(
    String profileId,
    String episodeId, {
    String? taskId,
  }) async {
    final raw = await plans.checkPlayback(profileId, episodeId, taskId: taskId);
    return Map<String, dynamic>.from(raw);
  }

  /// 开始播放会话。
  Future<Map<String, dynamic>> startSession(
    String profileId,
    String episodeId, {
    String? taskId,
  }) async {
    final raw = await plans.createSession(profileId, episodeId, taskId: taskId);
    return Map<String, dynamic>.from(raw);
  }

  /// 播放授权：把后端 `/api/play/authorize` 的一次调用，拆成
  /// 「播放前检查 → 开会话 → 拼响应」三步走本地。
  ///
  /// 被拒时（禁播时段 / 额度用完 / 先完成计划）抛 [LocalPlayException]，
  /// 字段与 [ApiException] 对齐（`code` / `message` / `data`），
  /// 所以播放页的错误分支一行都不用改。
  ///
  /// 通过时返回：
  ///   * `sessionId` / `mediaUrl` / `mediaType` / `episode` —— 播放器主路径
  ///   * `quota` / `task` / `softLock` / `lockAfterEpisode` —— 配额与软锁
  ///   * `resumePositionSec` —— 续播位置（本地 `watch_progress`）
  ///
  /// 注意：订阅类字段（`pointWords`、`subtitles`）在 `episode` 里，
  /// 由 [ContentRepo.episode] 带出来。
  Future<Map<String, dynamic>> authorizePlay(
    String profileId,
    String episodeId, {
    String? taskId,
  }) async {
    final check = await checkPlayback(profileId, episodeId, taskId: taskId);
    final error = check['error']?.toString() ?? '';
    if (error.isNotEmpty) {
      throw LocalPlayException(
        error,
        (check['message'] ?? '现在不能播放').toString(),
        check,
      );
    }

    final session = await startSession(profileId, episodeId, taskId: taskId);
    final episode = check['episode'] is Map
        ? Map<String, dynamic>.from(check['episode'] as Map)
        : <String, dynamic>{};

    // 续播位置：本地 watch_progress（没有就是 0）。
    final progressRows = await db.query(
      'watch_progress',
      columns: <String>['position_sec'],
      where: 'profile_id = ? AND episode_id = ?',
      whereArgs: <Object?>[profileId, episodeId],
      limit: 1,
    );
    final resume = progressRows.isEmpty ? 0 : toInt(progressRows.first['position_sec']);

    // 剧集详情：字幕轨 / 封面 / 时长 / 媒体地址。
    // checkPlayback 带回来的是原始 row（`media_url` snake_case），
    // 而播放页要的是后端 JSON 形状（`mediaUrl` 驼峰），所以这里用
    // ContentRepo.episode 再取一次，两边字段都能拿到。
    final detail = await contents.episode(episodeId);
    final subtitles = (detail?['subtitles'] as List<Object?>?) ?? const <Object?>[];
    final mediaUrl = (detail?['mediaUrl'] as String?) ??
        (episode['media_url'] as String?) ??
        (episode['mediaUrl'] as String?) ??
        '';

    return <String, dynamic>{
      'sessionId': session['sessionId'],
      'profileId': profileId,
      'episodeId': episodeId,
      'taskId': taskId,
      'mediaType': check['mediaType'] ?? session['mediaType'],
      'mediaUrl': mediaUrl,
      'resumePositionSec': resume,
      'quota': check['quota'],
      'task': check['task'],
      'softLock': check['softLock'] ?? false,
      'lockAfterEpisode': check['lockAfterEpisode'] ?? false,
      'message': check['message'],
      'episode': <String, dynamic>{
        ...episode,
        ...?detail,
        'subtitles': subtitles,
        // 点读词表：本地没有这层表，给空数组（播放器会自动跳过弹词）。
        'pointWords': const <Object?>[],
      },
    };
  }

  /// 剧集详情（播放队列 / 字幕 / 封面用）。
  Future<Map<String, dynamic>?> episode(String episodeId) => contents.episode(episodeId);

  /// 家长解锁：把额度「补」上去，等价于后端 `/api/parent/unlock`。
  ///
  /// 本地没有 `bonus_quota` 表，所以用「把今天的已用时长减回去」来达成
  /// 同样的效果 —— 对 `remainingSec` 来说二者等价，而且不需要改 schema。
  ///
  /// 返回 `{quota: <该媒体的最新配额>}`，页面把它塞回 `_quota` 即可。
  Future<Map<String, dynamic>> unlockSession({
    required String profileId,
    required String mediaType,
    int minutes = 15,
  }) async {
    final addSec = minutes * 60;
    if (addSec > 0) {
      final today = logicalDate();
      await db.transaction((txn) async {
        final updated = await txn.rawUpdate(
          'UPDATE quota_usage SET used_sec = MAX(0, used_sec - ?) '
          'WHERE profile_id = ? AND usage_date = ? AND media_type = ?',
          <Object?>[addSec, profileId, today, mediaType],
        );
        // 今天还没用过（没有行）就不用减 —— 额度本来就是满的。
        if (updated == 0) return;
      });
    }
    final quota = await plans.homeQuota(profileId);
    final key = mediaType == 'audio' ? 'audio' : 'video';
    return <String, dynamic>{'quota': quota[key], 'minutes': minutes};
  }

  /* ================================================================== */
  /* 听听个性化推荐（移植自 server/src/recommend.js）                      */
  /* ================================================================== */

  /// 给某个孩子推荐下一条音频内容。
  ///
  /// 确定性打分（不引入机器学习）：
  ///   分数 = 0.5 × 完播率 + 0.3 × 遗忘曲线权重 + 0.2 × 级别接近度
  ///
  /// 两条硬性排除：刚听过（3 天内）的不推；正在播的（[excludeContentId]）不推。
  ///
  /// 返回 `{items: [...]}`，每条含 id/title/coverUrl/levelId/levelCode/
  /// type/audioScene/episodeCount/reason —— 与后端 `/recommend/audio` 一致。
  Future<Map<String, dynamic>> recommendAudio(
    String profileId, {
    int limit = 5,
    String? excludeContentId,
  }) async {
    final profileRows = await db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    if (profileRows.isEmpty) return <String, dynamic>{'items': const <Object?>[]};
    final currentLevel = toInt(profileRows.first['current_level_id']);

    final today = logicalDate();

    // 候选：全部在架的音频专辑。
    final rows = await db.rawQuery(
      'SELECT c.id, c.title, c.cover_url, c.level_id, c.type, c.category,\n'
      '       l.code AS level_code,\n'
      '       (SELECT COUNT(1) FROM episodes e WHERE e.content_id = c.id AND e.status = \'active\') AS episode_count\n'
      'FROM contents c LEFT JOIN levels l ON l.id = c.level_id\n'
      "WHERE c.status = 'active' AND c.type = 'audio' ORDER BY c.id",
    );
    if (rows.isEmpty) return <String, dynamic>{'items': const <Object?>[]};

    // 最近播放：每个内容最后听到哪、什么时候（用 watch_progress）。
    final progressRows = await db.rawQuery(
      'SELECT c.id AS content_id, MAX(wp.position_sec) AS position_sec,\n'
      '       MAX(wp.duration_sec) AS duration_sec, MAX(wp.updated_at) AS updated_at\n'
      'FROM watch_progress wp\n'
      'JOIN episodes e ON e.id = wp.episode_id\n'
      'JOIN contents c ON c.id = e.content_id\n'
      'WHERE wp.profile_id = ? GROUP BY c.id',
      <Object?>[profileId],
    );
    final progressMap = <String, Map<String, Object?>>{
      for (final r in progressRows) r['content_id'] as String: r,
    };

    // 最近 3 天听过的不再推。
    final cutoff = DateTime.now().toUtc().subtract(const Duration(days: 3)).toIso8601String();
    final recentRows = await db.rawQuery(
      'SELECT DISTINCT e.content_id FROM history h\n'
      'JOIN episodes e ON e.id = h.episode_id\n'
      'WHERE h.profile_id = ? AND h.updated_at >= ?',
      <Object?>[profileId, cutoff],
    );
    final recent = recentRows.map((r) => r['content_id'] as String).toSet();

    final scored = <Map<String, Object?>>[];
    for (final c in rows) {
      final id = c['id'] as String;
      if (excludeContentId != null && id == excludeContentId) continue;
      if (recent.contains(id)) continue;

      final prog = progressMap[id];
      final dayGap = prog?['updated_at'] != null
          ? DateTime.parse('${today}T00:00:00Z')
                  .difference(DateTime.parse(prog!['updated_at'] as String))
                  .inDays
          : null;

      final score = 0.5 * _completionRate(prog) +
          0.3 * _forgettingWeight(dayGap) +
          0.2 * _levelProximity(currentLevel, toInt(c['level_id']));

      scored.add(<String, Object?>{
        'id': id,
        'title': c['title'],
        'coverUrl': c['cover_url'] ?? '',
        'levelId': toInt(c['level_id']),
        'levelCode': c['level_code'] ?? '',
        'type': c['type'],
        'audioScene': c['category'] ?? '',
        'episodeCount': toInt(c['episode_count']),
        'reason': _buildReason(dayGap),
        '_score': score,
      });
    }

    scored.sort((a, b) => (b['_score']! as double).compareTo(a['_score']! as double));
    final items = scored
        .take(limit.clamp(1, 20))
        .map((e) => Map<String, dynamic>.from(e)..remove('_score'))
        .toList(growable: false);
    return <String, dynamic>{'items': items};
  }

  /// 艾宾浩斯式权重：距上次学习的天数 → 0..1（越久没听越值得推）。
  double _forgettingWeight(int? daysSince) {
    if (daysSince == null) return 1; // 从没听过，最值得推
    if (daysSince <= 0) return 0.05;
    if (daysSince <= 1) return 0.2;
    if (daysSince <= 3) return 0.45;
    if (daysSince <= 7) return 0.7;
    if (daysSince <= 15) return 0.9;
    return 1;
  }

  /// 级别接近度：同级别 1，差 1 级 0.7，差 2 级 0.4，再远 0.1。
  double _levelProximity(int targetLevel, int contentLevel) {
    final diff = (targetLevel - contentLevel).abs();
    if (diff == 0) return 1;
    if (diff == 1) return 0.7;
    if (diff == 2) return 0.4;
    return 0.1;
  }

  /// 完播率：看过越多、完成度越高，说明孩子喜欢这个题材。
  double _completionRate(Map<String, Object?>? row) {
    if (row == null) return 0.5;
    final dur = toInt(row['duration_sec']);
    if (dur <= 0) return 0.5;
    final ratio = toInt(row['position_sec']) / dur;
    return ratio.clamp(0.0, 1.0);
  }

  /// 推荐理由（后端 buildReason 的中文文案）。
  String _buildReason(int? dayGap) {
    if (dayGap == null) return '还没听过，试试看';
    if (dayGap <= 1) return '最近在听，接着听';
    if (dayGap <= 7) return '几天没听，复习一下';
    return '很久没听，温故知新';
  }

  /* ================================================================== */
  /* 移植状态                                                            */
  /* ================================================================== */

  /// §12「未移植清单」已全部搬完 —— 录音、配音、测级、多版本媒体、合集、
  /// 播单、晋级挑战、课包、学习报告、内容收藏都在本地实现了。
  /// 详见 `docs/单机化评估.md` 第十三节。
  ///
  /// 唯一还需要外部的两件事：
  ///   * **媒体文件**（视频 / 音频）—— 既可以是 `https://nas/x.mp4`，
  ///     也可以是本地 `file:///...`，播放层自己解析，与本数据层无关。
  ///   * **个性化音频推荐** —— 本地实现见 [recommendAudio]（下方方法）。
  static const List<String> migrated = <String>[
    'recordings',
    'dubbing',
    'placement',
    'episodeMedia',
    'recommendAudio',
    'collections',
    'playlists',
    'courses',
    'challenges',
    'report',
    'favorites',
  ];

  /* ================================================================== */
  /* 内部：模型适配                                                      */
  /* ================================================================== */

  /// 级别 row → 模型。注意单机 schema 的列名是 `code`，模型读的是
  /// `external_code` / `externalCode`，所以要手动改名。
  models.Level _toLevel(Map<String, Object?> row) {
    return models.Level.fromJson(<String, dynamic>{
      'id': toInt(row['id']),
      'externalCode': row['code'],
      'name': row['name'],
      'stage': row['stage'],
      'ageMin': toInt(row['age_min']),
      'ageMax': toInt(row['age_max']),
      'targetVideoMin': toInt(row['target_video_min']),
      'targetAudioMin': toInt(row['target_audio_min']),
      'wordTarget': toInt(row['word_target']),
      'hoursTarget': toInt(row['hours_target']),
      'description': row['description'],
      'sort': toInt(row['sort']),
    });
  }

  /// 本地词 → 后端 `serializeWord()` 的形状（含 `extra` 里的进度字段）。
  Map<String, dynamic> _toWordJson(local_words.WordItem item) {
    final extra = item.extra;
    return <String, dynamic>{
      'id': item.id,
      'kind': item.kind,
      'text': item.text,
      'phonetic': item.phonetic,
      'meaning': item.meaning,
      'example': item.example,
      'exampleMeaning': item.exampleMeaning,
      'imageUrl': item.imageUrl,
      'audioUrl': item.audioUrl,
      'levelId': item.levelId,
      'contentId': item.contentId,
      'episodeId': item.episodeId,
      'atSec': item.atSec,
      'category': item.category,
      'status': item.status,
      'seenCount': toInt(extra['seenCount']),
      'correctCount': toInt(extra['correctCount']),
      'reviewStage': toInt(extra['reviewStage']),
      'nextReviewDate': extra['nextReviewDate'],
      'mastered': toBool(extra['mastered']),
      'favorite': toBool(extra['favorite']),
    };
  }

  /// 内容摘要补齐后端才有的字段。
  ///
  /// 单机 schema 没有 `form` / `audio_scene` / `favorite` / `view_count` /
  /// `season_count` / `seasons`，这里按类型给出可用的默认值：
  ///   * 音频 → `audio_album`，视频 → `series`（电影另算）
  ///   * 其余用「空 / 0 / false」，让 [models.ContentItem] 的 getter 走默认分支
  Map<String, dynamic> _decorateSummary(Map<String, dynamic> row, {String? form}) {
    final type = row['type']?.toString() ?? 'video';
    final resolvedForm = form ?? _guessForm(row);
    return <String, dynamic>{
      ...row,
      'form': resolvedForm,
      'audioScene': '',
      'favorite': false,
      'viewCount': 0,
      'seasonCount': 1,
      'seasons': const <Object?>[],
      // 后端 type 是 video / audio，本地一致，这里只是保证键存在。
      'type': type,
    };
  }

  /// 猜 `form`：音频一律 `audio_album`，视频里带「电影 / 影」的是 `film`。
  String _guessForm(Map<String, Object?> row) {
    final type = row['type']?.toString() ?? 'video';
    if (type == 'audio') return 'audio_album';
    return _looksLikeFilm(row) ? 'film' : 'series';
  }

  /// 是否是「电影」类内容（单机 schema 没有专门的列，按分类 / 标题近似）。
  bool _looksLikeFilm(Map<String, Object?> row) {
    final category = (row['category'] as String?) ?? '';
    final title = (row['title'] as String?) ?? '';
    final subtitle = (row['subtitle'] as String?) ?? '';
    bool hit(String s) => s.contains('电影') || s.contains('影');
    return hit(category) || hit(title) || hit(subtitle);
  }
}

/// 便捷扩展：把 `Future<LocalApp>` 直接 `await` 到嵌套调用里更顺手。
///
/// 用法：`final data = await (await localApp(context)).plans.todayPlan(...)`。
/// 有些页面比较深，重复写 `(await LocalApp.instance())` 很难读，
/// 可以先取到局部变量再用。
extension LocalAppX on LocalApp {
  /// 颜色便捷取用（给 UI 调试用，不参与业务）。
  static Color? get none => null;
}

/// 给 `AppState` 之类的非 Widget 上下文用的同步入口。
///
/// 注意：[LocalApp.instance] 是 Future，第一次调用会开库，所以这里
/// 只提供一个 `Completer` 友好的包装，不做任何额外缓存。
Future<LocalApp> localData() => LocalApp.instance();

/// 占位：让 `dart:async` 的 `Future` 在仅引用 `local_app.dart`
/// 的文件里也能正常解析（避免某些 lint 误报未使用 import）。
typedef LocalAppFuture = Future<LocalApp>;
