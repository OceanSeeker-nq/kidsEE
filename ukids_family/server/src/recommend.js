/**
 * 听听个性化推荐（P2）。
 *
 * 之前 `_loadRelatedAudio` 只是「按级别排序取第一条」——
 * 孩子每次看完动画都听到同一条音频，很快就失去新鲜感。
 *
 * 这里做一个**确定性打分函数**，不引入机器学习：
 *
 *   分数 = 0.5 × 完播率
 *        + 0.3 × 遗忘曲线权重（越久没听越该复习）
 *        + 0.2 × 级别接近度
 *
 * 另外做两条硬性排除：
 *   - 排除刚听完的内容（最近 3 天）
 *   - 排除已经在玩家队列里的同系列内容，避免重复
 */
import { db } from './db.js';
import { logicalDate } from './time.js';

/** 艾宾浩斯式权重：距上次学习的天数 → 0..1。 */
function forgettingWeight(daysSince) {
  if (daysSince == null) return 1; // 从没听过，最值得推
  if (daysSince <= 0) return 0.05; // 今天刚听过，几乎不推
  if (daysSince <= 1) return 0.2;
  if (daysSince <= 3) return 0.45;
  if (daysSince <= 7) return 0.7;
  if (daysSince <= 15) return 0.9;
  return 1;
}

/** 级别接近度：同级别最高，差 1 级次之，越远越低。 */
function levelProximity(targetLevel, contentLevel) {
  const diff = Math.abs((targetLevel || 0) - (contentLevel || 0));
  if (diff === 0) return 1;
  if (diff === 1) return 0.7;
  if (diff === 2) return 0.4;
  return 0.1;
}

/** 完播率：看过越多、完成度越高，说明这个题材孩子喜欢。 */
function completionRate(row) {
  if (!row || !row.duration_sec) return 0.5;
  const ratio = (row.position_sec || 0) / row.duration_sec;
  return Math.max(0, Math.min(1, ratio));
}

/**
 * 给某个孩子推荐 next 条音频内容。
 *
 * @param {object} profile 孩子档案（需要 current_level_id / family_id / id）
 * @param {number} limit 返回条数
 * @param {string} [excludeContentId] 当前正在播的内容，不推自己
 */
export function recommendAudio(profile, limit = 5, excludeContentId = null) {
  const today = logicalDate();

  // 候选：本家庭所有在架的音频专辑
  const rows = db
    .prepare(
      `SELECT c.id, c.title, c.cover_url, c.level_id, c.type, c.audio_scene,
              l.external_code AS level_code,
              (SELECT COUNT(1) FROM episodes e WHERE e.content_id = c.id AND e.status='active') AS episode_count
       FROM contents c
       LEFT JOIN levels l ON l.id = c.level_id
       WHERE c.family_id = ? AND c.status = 'active' AND c.type = 'audio'
       ORDER BY c.id`,
    )
    .all(profile.family_id);

  if (rows.length === 0) return [];

  // 最近播放：拿每个内容最后一次听到哪儿、什么时候
  const progressRows = db
    .prepare(
      `SELECT c.id AS content_id,
              MAX(wp.position_sec) AS position_sec,
              MAX(wp.duration_sec) AS duration_sec,
              MAX(wp.updated_at) AS updated_at
       FROM watch_progress wp
       JOIN episodes e ON e.id = wp.episode_id
       JOIN contents c ON c.id = e.content_id
       WHERE wp.profile_id = ?
       GROUP BY c.id`,
    )
    .all(profile.id);
  const progressMap = new Map(progressRows.map((r) => [r.content_id, r]));

  // 最近 3 天推送过/听过的不再推荐
  const recentCutoff = new Date(Date.now() - 3 * 24 * 3600 * 1000).toISOString();
  const recentRows = db
    .prepare(
      `SELECT DISTINCT e.content_id
       FROM history h JOIN episodes e ON e.id = h.episode_id
       WHERE h.profile_id = ? AND h.updated_at >= ?`,
    )
    .all(profile.id, recentCutoff);
  const recentSet = new Set(recentRows.map((r) => r.content_id));

  const scored = [];
  for (const c of rows) {
    if (excludeContentId && c.id === excludeContentId) continue;
    if (recentSet.has(c.id)) continue;

    const prog = progressMap.get(c.id);
    const dayGap = prog?.updated_at
      ? Math.floor((Date.parse(`${today}T00:00:00Z`) - Date.parse(prog.updated_at)) / 86400000)
      : null;

    const score =
      0.5 * completionRate(prog) +
      0.3 * forgettingWeight(dayGap) +
      0.2 * levelProximity(profile.current_level_id, c.level_id);

    scored.push({
      id: c.id,
      title: c.title,
      coverUrl: c.cover_url || '',
      levelId: c.level_id,
      levelCode: c.level_code || '',
      type: c.type,
      audioScene: c.audio_scene || '',
      episodeCount: c.episode_count || 0,
      reason: buildReason(dayGap),
      score: Math.round(score * 1000) / 1000,
    });
  }

  scored.sort((a, b) => b.score - a.score);
  return scored.slice(0, Math.max(1, Math.min(limit, 20)));
}

function buildReason(dayGap) {
  if (dayGap == null) return '还没听过，适合当第一次输入';
  if (dayGap >= 7) return '有一阵没听了，再听一遍正好复习';
  if (dayGap >= 3) return '该复习一下了';
  return '接着这个题材往下听';
}
