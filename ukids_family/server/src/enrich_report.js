/**
 * 阶段 3：启蒙报告。
 *
 * 在原有日/周/月「时长 + 完成率」报告之上，
 * 增加家长真正关心的学习维度：
 *  - 词汇：新学 / 已掌握 / 待复习
 *  - 跟读：提交次数 / 平均分 / 最好成绩
 *  - 互动：单词复习次数
 *
 * 数据全部来自 word_progress / recordings，
 * 不引入新的埋点。
 */
import { db } from './db.js';
import { addDays, logicalDate } from './time.js';

/** 某天的启蒙维度数据。 */
export function enrichmentForDate(profileId, date) {
  // 词汇：当天有 last_seen_at 的
  const wordsToday = db
    .prepare(
      `SELECT COUNT(*) AS n FROM word_progress
       WHERE profile_id = ? AND date(last_seen_at) = ?`,
    )
    .get(profileId, date).n;

  const masteredToday = db
    .prepare(
      `SELECT COUNT(*) AS n FROM word_progress
       WHERE profile_id = ? AND mastered = 1 AND date(last_seen_at) = ?`,
    )
    .get(profileId, date).n;

  const dueToday = db
    .prepare(
      `SELECT COUNT(*) AS n FROM word_progress
       WHERE profile_id = ? AND mastered = 0 AND next_review_date IS NOT NULL AND next_review_date <= ?`,
    )
    .get(profileId, date).n;

  // 跟读
  const rec = db
    .prepare(
      `SELECT COUNT(*) AS n, COALESCE(AVG(score), 0) AS avg, COALESCE(MAX(score), 0) AS best
       FROM recordings WHERE profile_id = ? AND date(created_at) = ?`,
    )
    .get(profileId, date);

  // 任务完成
  const tasks = db
    .prepare(
      `SELECT
        SUM(CASE WHEN t.status = 'completed' THEN 1 ELSE 0 END) AS done,
        COUNT(*) AS total
       FROM daily_tasks t
       JOIN daily_plans p ON p.id = t.plan_id
       WHERE p.profile_id = ? AND p.plan_date = ?`,
    )
    .get(profileId, date);

  return {
    date,
    wordsLearned: wordsToday,
    wordsMastered: masteredToday,
    wordsDue: dueToday,
    recordings: rec?.n || 0,
    avgScore: Math.round(rec?.avg || 0),
    bestScore: rec?.best || 0,
    tasksDone: tasks?.done || 0,
    tasksTotal: tasks?.total || 0,
    interaction: wordsToday + (rec?.n || 0),
  };
}

/** 最近 N 天的启蒙趋势。 */
export function enrichmentTrend(profileId, endDate = logicalDate(), days = 7) {
  const list = [];
  for (let i = days - 1; i >= 0; i--) {
    const d = addDays(endDate, -i);
    list.push(enrichmentForDate(profileId, d));
  }
  const totals = list.reduce(
    (acc, d) => {
      acc.wordsLearned += d.wordsLearned;
      acc.wordsMastered += d.wordsMastered;
      acc.recordings += d.recordings;
      acc.interaction += d.interaction;
      acc.scoreSum += d.avgScore * d.recordings;
      acc.scoreCount += d.recordings;
      return acc;
    },
    { wordsLearned: 0, wordsMastered: 0, recordings: 0, interaction: 0, scoreSum: 0, scoreCount: 0 },
  );

  return {
    startDate: list[0]?.date || endDate,
    endDate,
    days: list,
    totals: {
      wordsLearned: totals.wordsLearned,
      wordsMastered: totals.wordsMastered,
      recordings: totals.recordings,
      interaction: totals.interaction,
      avgScore: totals.scoreCount ? Math.round(totals.scoreSum / totals.scoreCount) : 0,
    },
  };
}

/** 当前级别的完整学习概览（给家长看）。 */
export function learningSummary(profile) {
  const today = enrichmentForDate(profile.id, logicalDate());
  const week = enrichmentTrend(profile.id, today.date, 7);

  const totals = db
    .prepare(
      `SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN mastered = 1 THEN 1 ELSE 0 END) AS mastered,
        SUM(CASE WHEN mastered = 0 AND seen_count > 0 THEN 1 ELSE 0 END) AS learning
       FROM word_progress WHERE profile_id = ?`,
    )
    .get(profile.id);

  const recTotal = db
    .prepare('SELECT COUNT(*) AS n, COALESCE(AVG(score), 0) AS avg FROM recordings WHERE profile_id = ?')
    .get(profile.id);

  return {
    today,
    week,
    words: {
      total: totals?.total || 0,
      mastered: totals?.mastered || 0,
      learning: totals?.learning || 0,
    },
    speaking: {
      total: recTotal?.n || 0,
      avgScore: Math.round(recTotal?.avg || 0),
    },
  };
}
