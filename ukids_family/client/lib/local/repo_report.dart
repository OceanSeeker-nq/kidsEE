/// 学习报告的本地实现（启蒙维度 + 时长维度）。
///
/// 翻译自后端两份代码：
///   * `server/src/enrich_report.js` —— 启蒙维度：`enrichmentForDate()` /
///     `enrichmentTrend()` / `learningSummary()`，以及 `routes.js` 里
///     `/report/learning`、`/report/learning/trend`、`/report/learning/daily`
///     三个 handler 的取参与裁剪逻辑。
///   * `server/src/learning.js` —— 时长维度：`dailyReport()` / `weeklyReport()` /
///     `monthlyReport()`，以及 `routes.js` 里 `/report/daily`、`/report/weekly`、
///     `/report/monthly` 三个 handler。
///
/// **两个维度是分开的，不要混用**：
///   * 启蒙维度（[enrichmentForDate] / [enrichmentTrend] / [learningReport]）
///     回答「孩子今天学了几个词、跟读了几次、互动多少」——
///     数据全来自 `word_progress` / `recordings` / `daily_tasks`。
///   * 时长维度（[daily] / [weekly] / [monthly]）回答「看了多久、完成率多少」——
///     数据来自 `daily_plans` / `quota_usage`。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：`WHERE family_id = ?` 全部去掉。
///   * `levels.external_code` → `levels.code`（单机 schema 的列名）。
///   * 家庭设置表叫 `app_settings`（后端是 `settings`），键名不变
///     （`weekly_goal_min`）。
///   * 没有 `play_sessions` 表：后端 `dailyReport()` 的 `sessions` /
///     `categories` 是从播放会话明细聚合的，单机版改用 `quota_usage`
///     与当天任务的快照近似（字段名与形状保持完全一致，UI 不用改）。
///   * **没有 `content_progress` / `play_sessions`**，所以「分类时长」
///     在单机版是按任务的 `media_type` 归并的，`category` 恒为空串 ——
///     这是刻意取舍：单机不引入新的埋点表，宁可少一个分类维度。
///
/// 一处刻意**没有**忠实复刻后端的地方（已在方法注释里标注）：
///   * 后端 `enrichmentForDate()` 的 `wordsDue` 注释说是「待复习」，
///     但 SQL 实际是「没掌握且复习日已到」。这里保留后端的 SQL 语义，
///     因为家长看到的数字必须和历史一致。
///   * `learningSummary()` 里只算 `words.learning`（见过但没掌握），
///     没有 `due`，同样照抄。
///
/// 日期口径：`created_at` / `last_seen_at` 存的是 UTC ISO（[nowIso]），
/// 后端用 SQLite 的 `date(col)` 取字符串的日期部分。这里**逐字复用**
/// `date(col)`，保证单机与后端算出的「同一天」完全一致
/// （`date('2026-02-10T23:30:00.000Z')` → `2026-02-10`）。
library;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';
import 'repo_plan.dart';

/// 每周目标分钟的合法区间（对齐后端 `Math.max(0, Math.min(10080, ...))`）。
const int kMaxWeeklyGoalMin = 10080;

/// 每周目标的默认值（对齐后端 `Number(goalRow?.value) || 150`）。
const int kDefaultWeeklyGoalMin = 150;

/// 学习报告数据访问层。
class ReportRepo {
  ReportRepo(this._db);

  final Database _db;

  /// 计划仓库：报告的时长维度要复用它的 `dailyReport`（含计划序列化）。
  ///
  /// 为什么不在这里重写一份 `serializePlan`：计划结构一旦调整，
  /// 两份实现必然写歪，报告的 `requiredDone` / `completionPct` 就会
  /// 和「今日计划」页显示的进度对不上 —— 对家长来说这是最刺眼的 bug。
  ///
  /// ⚠️ [PlanRepo.dailyReport] 内部自己开事务，所以 [daily] / [weekly] /
  /// [monthly] 都**不能**再套一层 `_db.transaction`（sqflite 事务不可嵌套）。
  late final PlanRepo _plans = PlanRepo(_db);

  /* ================================================================== */
  /* 启蒙维度（enrich_report.js）                                        */
  /* ================================================================== */

  /// 某一天的启蒙维度数据（对齐后端 `enrichmentForDate()`）。
  ///
  /// 返回字段：
  ///   * `date`            —— 原样回传的日期
  ///   * `wordsLearned`    —— 当天有 `last_seen_at` 的词数（＝当天碰过的词）
  ///   * `wordsMastered`   —— 其中已掌握的词数
  ///   * `wordsDue`        —— **当前**没掌握且复习日已到（`<= date`）的词数。
  ///     注意这不严格是「当天到期」：它是「到 `date` 为止仍然欠着的」，
  ///     所以才叫 due 而不是 dueToday（后端也是这个语义，见文件头注释）。
  ///   * `recordings`      —— 当天录音次数
  ///   * `avgScore` / `bestScore` —— 当天开口分的均值（四舍五入）与最高分。
  ///     **没有录音时 avgScore 是 0，不是空值** —— 后端 `Math.round(0 || 0)`。
  ///   * `tasksDone` / `tasksTotal` —— 当天计划里的任务完成数 / 总数
  ///     （含选做任务，因为是 `COUNT(*)`，没有按 `required` 过滤）
  ///   * `interaction`     —— 「互动量」＝碰过的词数 + 录音次数
  ///
  /// 每一天各打 4 次库（词汇 ×3 + 录音 / 任务），趋势接口 N 天就是 4N 次。
  /// 单机 SQLite 是本地文件，这个量级完全没问题；**不要**为了省查询
  /// 改成一次 GROUP BY —— 那样会把「due 是累计的」这层语义搞丢。
  Future<Map<String, Object?>> enrichmentForDate(
    String profileId,
    String date,
  ) async {
    // 词汇：当天有 last_seen_at 的（`date()` 用法与后端逐字一致）。
    final wordsToday = _n(
      await _db.rawQuery(
        '''
        SELECT COUNT(*) AS n FROM word_progress
        WHERE profile_id = ? AND date(last_seen_at) = ?
        ''',
        <Object?>[profileId, date],
      ),
    );

    final masteredToday = _n(
      await _db.rawQuery(
        '''
        SELECT COUNT(*) AS n FROM word_progress
        WHERE profile_id = ? AND mastered = 1 AND date(last_seen_at) = ?
        ''',
        <Object?>[profileId, date],
      ),
    );

    // 待复习：没掌握 + 有复习日 + 复习日已到。**与 date 当天无关**。
    final dueToday = _n(
      await _db.rawQuery(
        '''
        SELECT COUNT(*) AS n FROM word_progress
        WHERE profile_id = ? AND mastered = 0
          AND next_review_date IS NOT NULL AND next_review_date <= ?
        ''',
        <Object?>[profileId, date],
      ),
    );

    // 跟读：次数 / 平均分 / 最好分。
    final recRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS n, COALESCE(AVG(score), 0) AS avg,
        COALESCE(MAX(score), 0) AS best
      FROM recordings WHERE profile_id = ? AND date(created_at) = ?
      ''',
      <Object?>[profileId, date],
    );
    final recCount = _n(recRows, 'n');
    final recAvg = _avg(recRows, 'avg');
    final recBest = _n(recRows, 'best');

    // 任务完成：join daily_plans 拿 plan_date（任务本身没有日期）。
    // 注意 `SUM(...)` 在没有行时是 NULL，`_n()` 会兜成 0，
    // 等价于后端的 `tasks?.done || 0`。
    final taskRows = await _db.rawQuery(
      '''
      SELECT
        SUM(CASE WHEN t.status = 'completed' THEN 1 ELSE 0 END) AS done,
        COUNT(*) AS total
      FROM daily_tasks t
      JOIN daily_plans p ON p.id = t.plan_id
      WHERE p.profile_id = ? AND p.plan_date = ?
      ''',
      <Object?>[profileId, date],
    );

    return <String, Object?>{
      'date': date,
      'wordsLearned': wordsToday,
      'wordsMastered': masteredToday,
      'wordsDue': dueToday,
      'recordings': recCount,
      'avgScore': recAvg.round(),
      'bestScore': recBest,
      'tasksDone': _n(taskRows, 'done'),
      'tasksTotal': _n(taskRows, 'total'),
      'interaction': wordsToday + recCount,
    };
  }

  /// 最近 [days] 天的启蒙趋势（对齐后端 `enrichmentTrend()`）。
  ///
  /// [endDate] 缺省是**逻辑日**（凌晨 04:00 前算前一天，与后端一致）。
  /// [days] 按 `1..90` 裁剪 —— 后端 handler 里是
  /// `Math.min(Math.max(Number(days) || 7, 1), 90)`，这里同样处理。
  ///
  /// 返回：
  ///   * `startDate` / `endDate` —— 区间端点（含）
  ///   * `days` —— 逐日数据，**从旧到新**（画折线图直接按顺序喂）
  ///   * `totals` —— 汇总：词数 / 录音数 / 互动量相加，
  ///     `avgScore` 是按**录音次数加权**的平均
  ///     （`Σ(avgScore × recordings) / Σ recordings`）——
  ///     不是「每日平均分的平均」，否则没录音的那天会把均值拖低。
  Future<Map<String, Object?>> enrichmentTrend(
    String profileId, {
    String? endDate,
    int days = 7,
  }) async {
    final end = endDate ?? logicalDate();
    final safeDays = days < 1 ? 1 : (days > 90 ? 90 : days);

    final list = <Map<String, Object?>>[];
    for (var i = safeDays - 1; i >= 0; i--) {
      list.add(await enrichmentForDate(profileId, addDays(end, -i)));
    }

    var wordsLearned = 0;
    var wordsMastered = 0;
    var recordings = 0;
    var interaction = 0;
    var scoreSum = 0.0;
    var scoreCount = 0;
    for (final d in list) {
      final recCount = toInt(d['recordings']);
      final avg = toInt(d['avgScore']);
      wordsLearned += toInt(d['wordsLearned']);
      wordsMastered += toInt(d['wordsMastered']);
      recordings += recCount;
      interaction += toInt(d['interaction']);
      // 加权：没有录音的日子不参与平均分计算。
      scoreSum += avg * recCount;
      scoreCount += recCount;
    }

    return <String, Object?>{
      'startDate': list.isEmpty
          ? end
          : (list.first['date'] as String? ?? end),
      'endDate': end,
      'days': list,
      'totals': <String, Object?>{
        'wordsLearned': wordsLearned,
        'wordsMastered': wordsMastered,
        'recordings': recordings,
        'interaction': interaction,
        // `scoreCount ? Math.round(scoreSum / scoreCount) : 0`
        'avgScore': scoreCount > 0 ? (scoreSum / scoreCount).round() : 0,
      },
    };
  }

  /// 家长端的完整学习概览（对齐后端 `learningSummary()`）。
  ///
  /// 只用到 [profileId]，不需要整个 profile 对象 —— 后端传 profile 是因为
  /// 它要先按 `family_id` 取孩子；单机版只有一个家庭，直接给 id 更简单。
  ///
  /// 返回：
  ///   * `today`    —— [enrichmentForDate] 的结果（逻辑日）
  ///   * `week`     —— [enrichmentTrend] 7 天（以 today 为终点）
  ///   * `words`    —— 词库总量 / 已掌握 / 学习中
  ///   * `speaking` —— 跟读总次数 / 历史平均分
  ///
  /// `words.learning` 的定义是「**见过但没掌握**」（`seen_count > 0`），
  /// 所以 `total = mastered + learning + 还没开始学的词`，
  /// 三项不等于 total。这不是 bug，是后端刻意区分「在学」和「没碰过」。
  Future<Map<String, Object?>> learningReport(String profileId) async {
    final today = await enrichmentForDate(profileId, logicalDate());
    final week = await enrichmentTrend(
      profileId,
      endDate: today['date'] as String?,
      days: 7,
    );

    final wordRows = await _db.rawQuery(
      '''
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN mastered = 1 THEN 1 ELSE 0 END) AS mastered,
        SUM(CASE WHEN mastered = 0 AND seen_count > 0 THEN 1 ELSE 0 END) AS learning
      FROM word_progress WHERE profile_id = ?
      ''',
      <Object?>[profileId],
    );

    final recRows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS n, COALESCE(AVG(score), 0) AS avg
      FROM recordings WHERE profile_id = ?
      ''',
      <Object?>[profileId],
    );

    return <String, Object?>{
      'today': today,
      'week': week,
      'words': <String, Object?>{
        'total': _n(wordRows, 'total'),
        'mastered': _n(wordRows, 'mastered'),
        'learning': _n(wordRows, 'learning'),
      },
      'speaking': <String, Object?>{
        'total': _n(recRows, 'n'),
        'avgScore': _avg(recRows, 'avg').round(),
      },
    };
  }

  /* ================================================================== */
  /* 时长维度（learning.js）                                             */
  /* ================================================================== */

  /// 某天的时长报告（对齐后端 `dailyReport()`，路由 `/report/daily`）。
  ///
  /// [date] 缺省是逻辑日。**未来日期不在这里拦**（后端在 handler 里回 400），
  /// 单机没有 HTTP 层，所以由调用方决定要不要拦 —— 这里照常返回
  /// 「那一天的计划是 null、时长全 0」的空报告，比抛异常更好用。
  ///
  /// 返回字段（与后端逐字对齐，含 `totalSec` 这个单机版额外的便利字段）：
  ///   * `date` / `plan`（[PlanRepo.dailyReport] 的计划快照）
  ///   * `quota` —— 当天配额快照（`video` / `audio` 两份的合并结构，
  ///     见 [PlanRepo.homeQuota] 的注释；单机版没有 `quota_rules`）
  ///   * `videoSec` / `audioSec` / `videoMin` / `audioMin`
  ///   * `sessions` —— 按媒体类型的用量（单机没有 `play_sessions`，
  ///     用 `quota_usage` 聚合，形状与后端 `GROUP BY media_type` 一致）
  ///   * `categories` —— 分类时长；单机版 `category` 恒为 `''`（见文件头）
  ///   * `requiredDone` / `requiredCount` / `completionPct`
  Future<Map<String, Object?>> daily(String profileId, {String? date}) async {
    final day = date ?? logicalDate();
    return _plans.dailyReport(profileId, day);
  }

  /// 最近 7 天的时长报告（对齐后端 `weeklyReport()`，路由 `/report/weekly`）。
  ///
  /// [endDate] 缺省是逻辑日，区间是 `[endDate - 6, endDate]`。
  ///
  /// 与后端的差异：后端把 `startDate` / `endDate` 放在**最前**，这里同样。
  /// 汇总口径全部照抄：
  ///   * `totals.completionPct` 用「总完成数 / 总任务数」而不是每日完成率的均值
  ///     （否则任务少的哪天会被放大）。
  ///   * `categories` 按 `媒体类型:分类` 归并秒数，再换算成分钟。
  ///   * `goalMin` 读家庭设置 `weekly_goal_min`，缺省 [kDefaultWeeklyGoalMin]，
  ///     并夹在 `0..10080`（一周的分钟数）之间。
  ///   * `goalTotalMin` 是**实际**看+听的总分钟，`goalPct` 是达成百分比。
  ///     `goalMin == 0` 时不除零，直接给 0。
  ///   * `streak` 是「截至 endDate 的连续完成天数」（今天没完成不清零）。
  ///   * `suggestions` 是家长建议文案，规则见 [_buildSuggestions]。
  Future<Map<String, Object?>> weekly(
    String profileId, {
    String? endDate,
  }) async {
    final end = endDate ?? logicalDate();
    final dates = lastNDates(end, 7);

    // 先算逐日报告，后面的汇总、分类、建议全从这里派发。
    final days = <Map<String, Object?>>[];
    for (final date in dates) {
      days.add(await _plans.dailyReport(profileId, date));
    }

    var videoSec = 0;
    var audioSec = 0;
    var requiredDone = 0;
    var requiredCount = 0;
    var activeDays = 0;
    // key = '<mediaType>:<category>' → 秒数（Map 保序，与后端一致）。
    final categories = <String, int>{};
    for (final d in days) {
      videoSec += toInt(d['videoSec']);
      audioSec += toInt(d['audioSec']);
      requiredDone += toInt(d['requiredDone']);
      requiredCount += toInt(d['requiredCount']);
      if (toInt(d['requiredCount']) > 0) activeDays++;
      for (final c in (d['categories'] as List<Object?>? ?? const <Object?>[])) {
        final m = c as Map<String, Object?>;
        final key = '${m['mediaType']}:${m['category']}';
        categories[key] = (categories[key] ?? 0) + toInt(m['sec']);
      }
    }
    // activeDays 后端也算进累加器但没出现在返回体里 —— 这里留在局部变量
    // 里给 [_buildSuggestions] 用（它要判断「有没有活跃日」）。

    final goalMin = await _weeklyGoalMin();
    final goalTotalMin = _round1((videoSec + audioSec) / 60);

    return <String, Object?>{
      'startDate': dates.first,
      'endDate': end,
      'days': days
          .map(
            (d) => <String, Object?>{
              'date': d['date'],
              'videoMin': d['videoMin'],
              'audioMin': d['audioMin'],
              'requiredDone': toInt(d['requiredDone']),
              'requiredCount': toInt(d['requiredCount']),
              'completionPct': toInt(d['completionPct']),
            },
          )
          .toList(growable: false),
      'totals': <String, Object?>{
        'videoMin': _round1(videoSec / 60),
        'audioMin': _round1(audioSec / 60),
        // 总完成数 / 总任务数（不是每日完成率的均值）。
        'completionPct': requiredCount > 0
            ? (requiredDone / requiredCount * 100).round()
            : 0,
      },
      'streak': await _streakFor(profileId, end),
      'goalMin': goalMin,
      'goalTotalMin': goalTotalMin,
      'goalPct': goalMin > 0 ? (goalTotalMin / goalMin * 100).round() : 0,
      'categories': categories.entries
          .map((e) {
            final parts = e.key.split(':');
            return <String, Object?>{
              'mediaType': parts[0],
              'category': parts.length > 1 ? parts[1] : '',
              'sec': e.value,
              'min': _round1(e.value / 60),
            };
          })
          .toList(growable: false),
      'suggestions': _buildSuggestions(
        videoSec: videoSec,
        audioSec: audioSec,
        requiredDone: requiredDone,
        requiredCount: requiredCount,
        activeDayCount: activeDays,
      ),
    };
  }

  /// 某个月的时长报告（对齐后端 `monthlyReport()`，路由 `/report/monthly`）。
  ///
  /// [month] 形如 `yyyy-MM`；格式不对（或没传）时回落到**逻辑日所在月**
  /// （对齐 handler 里的正则判断 + `logicalDate().slice(0, 7)`）。
  ///
  /// 只统计到**今天为止**的日子（`d <= today` 过滤），
  /// 所以月初打开这个接口不会看到一屏「未来全是 0」。
  ///
  /// 返回：
  ///   * `month` —— 规范化后的 `yyyy-MM`
  ///   * `days` —— 逐日：日期 / 看听分钟 / 必做完成数 / 计划状态
  ///   * `totals` —— 看听分钟、完成率、活跃天数、**满勤天数**
  ///     （`completedDays` ＝ 任务全做完的天数，周报里没有这个维度）
  ///   * `streak` —— 截至**今天**（不是月末）的连续天数
  ///
  /// 注意 `days` 里的 `planStatus` 直接取计划状态，没有计划时是
  /// `'none'`（后端 `plan?.status || 'none'`）。
  Future<Map<String, Object?>> monthly(
    String profileId, {
    String? month,
  }) async {
    final today = logicalDate();
    final normalized = _normalizeMonth(month, today);

    final regex = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(normalized);
    final year = int.tryParse(regex?.group(1) ?? '') ?? 1970;
    final mon = int.tryParse(regex?.group(2) ?? '') ?? 1;
    // `Date.UTC(year, mon, 0).getUTCDate()`：mon 是 1-based，
    // 传 mon（未减 1）再加 0 日 = 当月最后一天 → 得到当月天数。
    final daysInMonth = DateTime.utc(year, mon, 0).day;
    final cursor = '$normalized-01';

    final dates = <String>[
      for (var i = 0; i < daysInMonth; i++) addDays(cursor, i),
    ];

    final days = <Map<String, Object?>>[];
    var videoSec = 0;
    var audioSec = 0;
    var requiredDone = 0;
    var requiredCount = 0;
    var activeDays = 0;
    var completedDays = 0;

    for (final date in dates) {
      // 未来的日子不出现（月初打开时列表会短一些）。
      if (date.compareTo(today) > 0) break;

      final report = await _plans.dailyReport(profileId, date);
      final videoMin = _round1(toInt(report['videoSec']) / 60);
      final audioMin = _round1(toInt(report['audioSec']) / 60);
      final done = toInt(report['requiredDone']);
      final count = toInt(report['requiredCount']);
      final plan = report['plan'] as Map<String, Object?>?;

      days.add(<String, Object?>{
        'date': date,
        'videoMin': videoMin,
        'audioMin': audioMin,
        'requiredDone': done,
        'requiredCount': count,
        'planStatus': (plan?['status'] as String?) ?? 'none',
      });

      // 后端是「用回传的分钟数再换回秒」累加的，这里逐字照做：
      // 这样 `totals.videoMin` 与 `days[].videoMin` 相加完全一致，
      // 家长手动加一遍不会发现少了几秒。
      videoSec += (videoMin * 60).round();
      audioSec += (audioMin * 60).round();
      requiredDone += done;
      requiredCount += count;
      if (count > 0) activeDays++;
      if (count > 0 && done == count) completedDays++;
    }

    return <String, Object?>{
      'month': normalized,
      'days': days,
      'totals': <String, Object?>{
        'videoMin': _round1(videoSec / 60),
        'audioMin': _round1(audioSec / 60),
        'completionPct': requiredCount > 0
            ? (requiredDone / requiredCount * 100).round()
            : 0,
        'activeDays': activeDays,
        'completedDays': completedDays,
      },
      // 注意：月度报告的 streak 是「截至今天」，不是「截至月末」。
      'streak': await _streakFor(profileId, today),
    };
  }

  /* ================================================================== */
  /* 内部                                                                */
  /* ================================================================== */

  /// 取第一行的整数列 [key]，没有行 / NULL 都算 0。
  ///
  /// 等价于后端的 `row?.x || 0` 与 `SUM(...) === null ? 0`：SQLite 的
  /// `SUM()` 在没有行时返回 NULL，`toInt(null)` 正好也是 0。
  int _n(List<Map<String, Object?>> rows, [String key = 'n']) {
    if (rows.isEmpty) return 0;
    return toInt(rows.first[key]);
  }

  /// 取第一行的浮点列 [key]，没有行 / NULL 都算 0.0。
  ///
  /// `AVG()` 在没有行时是 NULL，COALESCE 已经兜了一层，
  /// 这里再兜一层是为了类型安全（`row['avg']` 是 `Object?`）。
  double _avg(List<Map<String, Object?>> rows, String key) {
    if (rows.isEmpty) return 0;
    final value = rows.first[key];
    if (value == null) return 0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0;
  }

  /// 读数家庭设置 `weekly_goal_min`，夹在 `0..[kMaxWeeklyGoalMin]`。
  ///
  /// 与后端一致：读不到 / 非数字 / 0 或负数 → 用 [kDefaultWeeklyGoalMin]。
  /// 注意 `0` 会被兜成 150（后端是 `Number(v) || 150`，而 `0 || 150 === 150`），
  /// 所以「目标设为 0 分钟」这种设置实际上等价于「用默认值」。
  Future<int> _weeklyGoalMin() async {
    final rows = await _db.query(
      'app_settings',
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>['weekly_goal_min'],
      limit: 1,
    );
    final raw = rows.isEmpty ? 0 : toInt(rows.first['value']);
    final value = raw == 0 ? kDefaultWeeklyGoalMin : raw;
    if (value < 0) return 0;
    if (value > kMaxWeeklyGoalMin) return kMaxWeeklyGoalMin;
    return value;
  }

  /// 连续完成天数（对齐后端 `streakFor(profileId, today)`）。
  ///
  /// 为什么不用 `learning_utils.dart` 的纯函数版 [streakFor]：那个要先把
  /// 全部完成日期查进 Set；这里逐日查（最多 400 次）更省内存，也避免
  /// 「400 天前那一天恰好没完成」的边界要额外处理。次数上限与后端一致。
  ///
  /// 关键语义：**今天还没完成不清零**（从昨天开始数）。
  Future<int> _streakFor(String profileId, String today) async {
    var cursor = today;
    var streak = 0;

    final todayRow = await _planRow(profileId, today);
    if (todayRow == null || (todayRow['status'] as String?) != 'completed') {
      cursor = addDays(today, -1);
    }

    for (var i = 0; i < 400; i++) {
      final plan = await _planRow(profileId, cursor);
      if (plan == null || (plan['status'] as String?) != 'completed') break;
      streak++;
      cursor = addDays(cursor, -1);
    }
    return streak;
  }

  /// 取某天的计划头（只为了看 `status`，不需要序列化整个计划）。
  Future<Map<String, Object?>?> _planRow(String profileId, String date) async {
    final rows = await _db.query(
      'daily_plans',
      columns: <String>['id', 'status'],
      where: 'profile_id = ? AND plan_date = ?',
      whereArgs: <Object?>[profileId, date],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 周报的家长建议（对齐后端 `buildSuggestions()`，规则与文案逐条照抄）。
  ///
  /// 顺序很重要：先看「有没有计划」，再看完成率，最后才是时长结构，
  /// 保证「还没生成计划」这种最要紧的提示永远排在第一条。
  List<String> _buildSuggestions({
    required int videoSec,
    required int audioSec,
    required int requiredDone,
    required int requiredCount,
    required int activeDayCount,
  }) {
    final tips = <String>[];
    final completion = requiredCount > 0 ? requiredDone / requiredCount : 0.0;

    if (activeDayCount == 0) {
      tips.add('今天还没有生成计划，去“今日计划”看看吧。');
    } else if (completion < 0.5) {
      tips.add('本周完成率偏低，可以把任务拆小一点，先完成核心视频。');
    } else if (completion > 0.85) {
      tips.add('本周完成得很稳定，继续保持固定的看与听时间。');
    }

    if (videoSec > audioSec * 3 && videoSec > 1800) {
      tips.add('视频时间明显多于音频，可以增加睡前或早晨的熏听。');
    }
    if (audioSec < 600) tips.add('本周音频熏听较少，试试每天固定 10 分钟。');

    if (tips.isEmpty) tips.add('保持现在的节奏，稳定比一次看很久更重要。');
    return tips;
  }

  /// 把 `yyyy-MM` 规范化；非法或为空时回落到 [today] 所在月份。
  String _normalizeMonth(String? month, String today) {
    final text = (month ?? '').trim();
    if (RegExp(r'^\d{4}-\d{2}$').hasMatch(text)) return text;
    return today.length >= 7 ? today.substring(0, 7) : today;
  }

  /// 对齐 `Math.round(x * 10) / 10`（保留 1 位小数）。
  double _round1(double value) => (value * 10).round() / 10;
}
