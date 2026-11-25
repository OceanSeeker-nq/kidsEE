/// 课包（本地 SQLite 版）。
///
/// 翻译自后端 `server/src/courses.js` + `server/src/routes.js` 的
/// 「阶段 2：课包」那段路由（admin courses / courses detail / step complete）。
///
/// 课包 = 一组**按顺序解锁**的剧集步骤 + 每步课后小测，用来承载
/// 「专题课」「自然拼读课」这类有教学顺序的内容。
///
/// 解锁规则（`courses.unlock_mode`）：
///   * `sequential`：完成第 N 步才能进第 N+1 步
///   * `free`：全部直接可播
///
/// **进度的存放方式（单机版的取舍）**
/// 后端 `course_progress` 是 `PRIMARY KEY (profile_id, course_id)`，
/// 一行代表「这个孩子在这个课包里走到第几步」（`step_no` = 已完成到第几步，
/// `score` = 历史最好分）。单机 schema 完全一样，所以直接沿用，
/// **不**改成「一步一行」—— 顺序推进语义下，一行就够，且天然幂等。
///
/// 与后端的差异：
///   * 没有 `family_id`：`createCourse` 不再校验内容归属。
///   * 完成步骤的经验奖励（后端 `growth.addExp(profileId, 15, ...)`）不在
///     这里做 —— 那是 [PlanRepo] / [GrowthRepo] 的职责，本文件只管进度。
///     需要发经验的调用方在 [completeStep] 成功后自己调。
///   * 管理端路由里的 audit 日志不存在。
library;

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 完成一步默认给多少分（后端 `Number(body.passScore) || 60`）。
const int kDefaultPassScore = 60;

/// 课包数据访问层（管理端 + 孩子端）。
class CoursesRepo {
  CoursesRepo(this._db);

  final Database _db;

  /* ================================================================== */
  /* 管理端                                                              */
  /* ================================================================== */

  /// 管理端：列出某内容下的全部课包（含步骤数）。
  ///
  /// 对齐后端 `listCourses()`：**不过滤 status**，归档的课包也要出现在
  /// 管理列表里，否则家长没法把它改回来。
  Future<List<Map<String, dynamic>>> listForContent(String contentId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT c.*, (SELECT COUNT(*) FROM course_steps s WHERE s.course_id = c.id) AS step_count
      FROM courses c WHERE c.content_id = ? ORDER BY c.created_at
      ''',
      <Object?>[contentId],
    );
    return rows.map(_serializeCourse).toList(growable: false);
  }

  /// 新建课包。返回 [detail] 同构的完整结构（`profileId = null`）。
  ///
  /// 缺省值对齐后端：标题 `'新课程'`，`unlockMode` 只认 `'free'`，
  /// 其余一律 `'sequential'`（顺序解锁是更安全的默认：
  /// 想乱序播的时候孩子吃亏，想顺序播的时候乱序会直接毁掉教学顺序）。
  Future<Map<String, dynamic>> createCourse(
    String contentId,
    Map<String, dynamic> body,
  ) async {
    final id = localUid('course');
    final now = nowIso();

    await _db.insert('courses', <String, Object?>{
      'id': id,
      'content_id': contentId,
      'title': _orElse(_text(body['title']).trim(), '新课程'),
      'description': _text(body['description']).trim(),
      'unlock_mode': body['unlockMode'] == 'free' ? 'free' : 'sequential',
      'status': 'active',
      'created_at': now,
      'updated_at': now,
    });

    return await detail(id, '') ?? _fallbackCourse(id, contentId);
  }

  /// 更新课包（局部）。不存在返回 null。
  ///
  /// 白名单字段：`title` / `description` / `unlockMode` / `status`。
  /// 没有任何可写字段时直接回当前详情，**不**刷新 `updated_at`
  /// （对齐后端 `if (!fields.length) return getCourse()`）。
  Future<Map<String, dynamic>?> updateCourse(
    String id,
    Map<String, dynamic> body,
  ) async {
    final rows = await _db.query(
      'courses',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    const map = <String, String>{
      'title': 'title',
      'description': 'description',
      'unlockMode': 'unlock_mode',
      'status': 'status',
    };
    final values = <String, Object?>{};
    for (final entry in map.entries) {
      if (!body.containsKey(entry.key)) continue;
      values[entry.value] = body[entry.key];
    }
    if (values.isEmpty) return detail(id, '');

    values['updated_at'] = nowIso();
    await _db.update(
      'courses',
      values,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return detail(id, '');
  }

  /// 归档课包（软删）。返回是否有行被改动。
  ///
  /// 为什么不物理删：`course_progress` 里存着孩子的学习进度，
  /// 真删课包会连带 CASCADE 掉进度 —— 家长误点一下就丢成绩。
  /// 归档只改 `status`，孩子端把 `status != 'active'` 的课包隐藏即可。
  Future<bool> archiveCourse(String id) async {
    final changed = await _db.update(
      'courses',
      <String, Object?>{'status': 'archived', 'updated_at': nowIso()},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return changed > 0;
  }

  /// 给课包加一步。返回 `{id}` 或 `{error}`。
  ///
  /// `error` 取值（对齐后端路由的 404 分支）：
  ///   * `COURSE_NOT_FOUND` —— 课包不存在
  ///   * `EPISODE_NOT_FOUND` —— 指定的剧集不存在
  ///
  /// 缺省值：`stepNo` → 当前最大步号 + 1，`title` → `第 N 步`，
  /// `passScore` → 60，`sort` → `(最大步号 + 1) * 10`
  /// （留出空位，将来插步骤不用重排所有人的 sort）。
  Future<Map<String, dynamic>> addStep(
    String courseId,
    Map<String, dynamic> body,
  ) async {
    final course = await _db.query(
      'courses',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[courseId],
      limit: 1,
    );
    if (course.isEmpty) {
      return <String, dynamic>{'error': 'COURSE_NOT_FOUND'};
    }

    final episodeId = _nullable(body['episodeId']);
    if (episodeId != null) {
      final ep = await _db.query(
        'episodes',
        columns: <String>['id'],
        where: 'id = ?',
        whereArgs: <Object?>[episodeId],
        limit: 1,
      );
      if (ep.isEmpty) {
        return <String, dynamic>{'error': 'EPISODE_NOT_FOUND'};
      }
    }

    final maxRows = await _db.rawQuery(
      'SELECT COALESCE(MAX(step_no), 0) AS n FROM course_steps WHERE course_id = ?',
      <Object?>[courseId],
    );
    final maxNo = toInt(maxRows.first['n']);
    final id = localUid('step');

    await _db.insert('course_steps', <String, Object?>{
      'id': id,
      'course_id': courseId,
      'step_no': _orDefault(toInt(body['stepNo']), maxNo + 1),
      'title': _orElse(_text(body['title']).trim(), '第 ${maxNo + 1} 步'),
      'episode_id': episodeId,
      // `body.quiz ? JSON.stringify(body.quiz) : ''` —— 空小测存空串而不是
      // 'null'，这样 [_decodeQuiz] 一眼就能区分「没有小测」和「坏数据」。
      'quiz_json': body['quiz'] == null ? '' : jsonEncode(body['quiz']),
      'pass_score': _orDefault(toInt(body['passScore']), kDefaultPassScore),
      'sort': _orDefault(toInt(body['sort']), (maxNo + 1) * 10),
      'created_at': nowIso(),
    });

    return <String, dynamic>{'id': id};
  }

  /// 更新一步（局部）。返回序列化后的步骤，不存在返回 null。
  ///
  /// 返回的是**平铺的步骤结构**（不是 `{id}`）：对齐后端路由
  /// `res.json(courseSvc.serializeStep(updated))`，管理端改完直接刷新那卡片。
  Future<Map<String, dynamic>?> updateStep(
    String stepId,
    Map<String, dynamic> body,
  ) async {
    final rows = await _db.query(
      'course_steps',
      where: 'id = ?',
      whereArgs: <Object?>[stepId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final values = <String, Object?>{};
    if (body.containsKey('title')) {
      values['title'] = _text(body['title']);
    }
    if (body.containsKey('episodeId')) {
      // 显式传空 → 解除与剧集的绑定（存 null 而不是空串，
      // 否则外键约束会因为 '' 不存在而报错）。
      values['episode_id'] = _nullable(body['episodeId']);
    }
    if (body.containsKey('quiz')) {
      values['quiz_json'] = body['quiz'] == null ? '' : jsonEncode(body['quiz']);
    }
    if (body.containsKey('passScore')) {
      values['pass_score'] = _orDefault(toInt(body['passScore']), kDefaultPassScore);
    }
    if (body.containsKey('stepNo')) {
      values['step_no'] = _orDefault(toInt(body['stepNo']), 1);
    }

    // 没有可写字段时回原始行（对齐后端 `if (!fields.length) return row`）。
    if (values.isEmpty) return _serializeStep(rows.first);

    await _db.update(
      'course_steps',
      values,
      where: 'id = ?',
      whereArgs: <Object?>[stepId],
    );

    final after = await _db.rawQuery(
      '''
      SELECT s.*, e.title AS episode_title, e.duration_sec, e.cover_url
      FROM course_steps s
      LEFT JOIN episodes e ON e.id = s.episode_id
      WHERE s.id = ?
      ''',
      <Object?>[stepId],
    );
    return after.isEmpty ? null : _serializeStep(after.first);
  }

  /// 物理删除一步。返回是否有行被删除。
  ///
  /// 这里**是**物理删（对齐后端 `deleteStep`）：步骤没有自己的进度记录，
  /// `course_progress` 只记「走到第几步」，删步骤不会丢孩子的成绩。
  Future<bool> deleteStep(String stepId) async {
    final deleted = await _db.delete(
      'course_steps',
      where: 'id = ?',
      whereArgs: <Object?>[stepId],
    );
    return deleted > 0;
  }

  /* ================================================================== */
  /* 孩子端                                                              */
  /* ================================================================== */

  /// 孩子端：课包 + 步骤 + 该孩子的解锁 / 完成状态。
  ///
  /// 对齐后端 `courseForProfile()`。核心在「哪一个步骤是解锁的」：
  ///   * 取该孩子的 `course_progress.step_no` 作为 `doneSteps`
  ///   * **顺序模式**：第 N 步解锁的条件是 `N <= doneSteps + 1`
  ///     （也就是「下一步永远可做」，再往后锁着）
  ///   * **自由模式**：全部解锁
  ///   * 第 N 步「已完成」的条件是 `N <= doneSteps`
  ///
  /// [profileId] 传空串时按「没有任何进度」处理 —— 家长端管理预览
  /// （[updateCourse] / [createCourse]）就靠这个拿步骤列表，
  /// 不然管理端还得伪造一个孩子 id。
  ///
  /// 返回结构：
  /// ```
  /// { id, contentId, title, description, unlockMode, status, stepCount,
  ///   steps: [{..., unlocked, done}],
  ///   progress: {stepNo, status, score, totalSteps, completedSteps, percent} }
  /// ```
  Future<Map<String, dynamic>?> detail(String courseId, String profileId) async {
    final courseRows = await _db.query(
      'courses',
      where: 'id = ?',
      whereArgs: <Object?>[courseId],
      limit: 1,
    );
    if (courseRows.isEmpty) return null;
    final course = courseRows.first;

    // 步骤按 (step_no, sort) 排 —— 后端是 `ORDER BY s.step_no, s.sort`，
    // 步号是主序，sort 只在同号时起作用（改步号过程中会出现重复号）。
    final stepRows = await _db.rawQuery(
      '''
      SELECT s.*, e.title AS episode_title, e.duration_sec, e.cover_url
      FROM course_steps s
      LEFT JOIN episodes e ON e.id = s.episode_id
      WHERE s.course_id = ?
      ORDER BY s.step_no, s.sort
      ''',
      <Object?>[courseId],
    );

    Map<String, Object?>? progressRow;
    if (profileId.isNotEmpty) {
      final rows = await _db.query(
        'course_progress',
        where: 'profile_id = ? AND course_id = ?',
        whereArgs: <Object?>[profileId, courseId],
        limit: 1,
      );
      if (rows.isNotEmpty) progressRow = rows.first;
    }

    final doneSteps = toInt(progressRow?['step_no']);
    final isFree = (course['unlock_mode'] as String?) == 'free';
    final totalSteps = stepRows.length;
    final completedSteps = doneSteps > totalSteps ? totalSteps : doneSteps;
    final completed = totalSteps > 0 && doneSteps >= totalSteps;

    final steps = stepRows.map((s) {
      final stepNo = toInt(s['step_no']);
      return _serializeStep(
        s,
        extra: <String, Object?>{
          'unlocked': isFree || stepNo <= doneSteps + 1,
          'done': stepNo <= doneSteps,
        },
      );
    }).toList(growable: false);

    return <String, dynamic>{
      ..._serializeCourse(course, stepCount: totalSteps),
      'stepCount': totalSteps,
      'steps': steps,
      'progress': <String, Object?>{
        'stepNo': doneSteps,
        // status 是**算出来的**，不读表里的值：表里的 status 可能是上一次
        // 写入时算的，步骤数后来变了就会不一致。
        'status': completed ? 'completed' : 'in_progress',
        'score': toInt(progressRow?['score']),
        'totalSteps': totalSteps,
        'completedSteps': completedSteps,
        'percent': totalSteps == 0
            ? 0
            : ((completedSteps / totalSteps) * 100).round(),
      },
    };
  }

  /// 完成某一步（本地权威）。
  ///
  /// 对齐后端 `completeStep()`：
  ///   * 只允许完成**已解锁**的步骤，否则 `{error: 'STEP_LOCKED'}`
  ///   * 进度**只前进不后退**（`nextNo = max(currentNo, stepNo)`）——
  ///     重做第 2 步不会把已经做完第 5 步的孩子退回第 2 步
  ///   * `score` 取历史最高（`MAX(score, ?)`），重考砸了不扣分
  ///
  /// `error` 取值（与后端路由的 400/404 分支一一对应）：
  ///   * `NO_STEPS` —— 课包还没有步骤
  ///   * `COURSE_NOT_FOUND` —— 课包不存在
  ///   * `INVALID_STEP` —— 步号非法（< 1 或 > 总步数）
  ///   * `STEP_LOCKED` —— 还没解锁
  ///
  /// 成功返回 `{ok: true, stepNo: 推进后的步号, completed: 是否整个课包完成}`。
  ///
  /// [passScore] 在本地版只是「这一步的及格线」的说明性参数：后端的
  /// `completeStep` 并不用它，进度照样推进 —— 这里保持一致，
  /// 因为孩子做错几道题就把整步卡死，体验上比不卡更糟。
  Future<Map<String, dynamic>> completeStep(
    String courseId,
    int stepNo,
    String profileId, {
    int score = 0,
    int passScore = kDefaultPassScore,
  }) async {
    final stepRows = await _db.query(
      'course_steps',
      columns: <String>['id'],
      where: 'course_id = ?',
      whereArgs: <Object?>[courseId],
      orderBy: 'step_no',
    );
    if (stepRows.isEmpty) {
      return <String, dynamic>{'error': 'NO_STEPS'};
    }

    final courseRows = await _db.query(
      'courses',
      where: 'id = ?',
      whereArgs: <Object?>[courseId],
      limit: 1,
    );
    if (courseRows.isEmpty) {
      return <String, dynamic>{'error': 'COURSE_NOT_FOUND'};
    }
    final isFree = (courseRows.first['unlock_mode'] as String?) == 'free';
    final totalSteps = stepRows.length;

    if (stepNo < 1 || stepNo > totalSteps) {
      return <String, dynamic>{'error': 'INVALID_STEP'};
    }

    return _db.transaction((txn) async {
      // 事务里再读一次进度：并发（家长端 / 播放结束回调同时触发）时，
      // 用事务外读到的旧值会算出错误的 nextNo。
      final existing = await txn.query(
        'course_progress',
        where: 'profile_id = ? AND course_id = ?',
        whereArgs: <Object?>[profileId, courseId],
        limit: 1,
      );
      final currentNo = existing.isEmpty ? 0 : toInt(existing.first['step_no']);

      if (!isFree && stepNo > currentNo + 1) {
        return <String, dynamic>{'error': 'STEP_LOCKED'};
      }

      // 只前进不后退。
      final nextNo = stepNo > currentNo ? stepNo : currentNo;
      final completed = nextNo >= totalSteps;
      final status = completed ? 'completed' : 'in_progress';
      final now = nowIso();
      final safeScore = score < 0 ? 0 : score;

      if (existing.isNotEmpty) {
        await txn.rawUpdate(
          'UPDATE course_progress '
          'SET step_no = ?, status = ?, score = MAX(score, ?), updated_at = ? '
          'WHERE profile_id = ? AND course_id = ?',
          <Object?>[nextNo, status, safeScore, now, profileId, courseId],
        );
      } else {
        await txn.insert('course_progress', <String, Object?>{
          'profile_id': profileId,
          'course_id': courseId,
          'step_no': nextNo,
          'status': status,
          'score': safeScore,
          'updated_at': now,
        });
      }

      // passScore / 单步结果只作为返回值给 UI 提示，不参与进度判断。
      return <String, dynamic>{
        'ok': true,
        'stepNo': nextNo,
        'completed': completed,
        'score': safeScore,
        'passed': safeScore >= passScore,
      };
    });
  }

  /* ================================================================== */
  /* 内部                                                                */
  /* ================================================================== */

  /// 课包 row → 对外结构（对齐后端 `serializeCourse`）。
  Map<String, dynamic> _serializeCourse(
    Map<String, Object?> row, {
    int? stepCount,
  }) {
    return <String, dynamic>{
      'id': row['id'],
      'contentId': row['content_id'],
      'title': row['title'],
      'description': row['description'],
      'unlockMode': row['unlock_mode'],
      'status': row['status'],
      'stepCount': stepCount ?? toInt(row['step_count']),
    };
  }

  /// 步骤 row → 对外结构（对齐后端 `serializeStep`）。
  ///
  /// `quiz` 是 JSON 解码后的对象；坏数据给 null 而不是抛异常 ——
  /// 一条脏的 `quiz_json` 不该让整个课包打不开。
  Map<String, dynamic> _serializeStep(
    Map<String, Object?> row, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) {
    return <String, dynamic>{
      'id': row['id'],
      'courseId': row['course_id'],
      'stepNo': toInt(row['step_no']),
      'title': row['title'],
      'episodeId': row['episode_id'],
      'episodeTitle': row['episode_title'],
      'quiz': _decodeQuiz(row['quiz_json']),
      'passScore': toInt(row['pass_score']),
      'sort': toInt(row['sort']),
      // 步骤关联剧集时顺手带上时长 / 封面，UI 不用再查一次。
      'durationSec': toInt(row['duration_sec']),
      'coverUrl': _text(row['cover_url']),
      ...extra,
    };
  }

  /// `quiz_json` → 解码结果；空 / 坏数据 → null。
  Object? _decodeQuiz(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// 课包刚插入、`detail()` 却查不到时的兜底结构（理论上不会走到）。
  Map<String, dynamic> _fallbackCourse(String id, String contentId) {
    return <String, dynamic>{
      'id': id,
      'contentId': contentId,
      'title': '新课程',
      'description': '',
      'unlockMode': 'sequential',
      'status': 'active',
      'stepCount': 0,
      'steps': <Map<String, dynamic>>[],
      'progress': <String, Object?>{
        'stepNo': 0,
        'status': 'in_progress',
        'score': 0,
        'totalSteps': 0,
        'completedSteps': 0,
        'percent': 0,
      },
    };
  }
}

/// 对齐 JS 的 `(n || fallback)`：0 也算「没给」。
int _orDefault(int value, int fallback) => value == 0 ? fallback : value;

/// 对齐 JS 的 `(s || fallback)`：空串也算「没给」。
String _orElse(String value, String fallback) =>
    value.isEmpty ? fallback : value;

/// 任何值 → 字符串（null → ''）。
String _text(Object? value) => value == null ? '' : value.toString();

/// 对齐后端的 `body.x || null`：空串也落成 null。
///
/// `episode_id` 是外键，空串会直接违反约束；null 才是「没有关联」。
String? _nullable(Object? value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}
