import crypto from 'node:crypto';
import { db } from './db.js';
import {
  addDays,
  isWeekend,
  lastNDates,
  logicalDate,
  logicalMinuteOfDay,
  nowIso,
  inQuietHours,
  weekStart,
  dayOfWeek,
} from './time.js';

const VIDEO_THRESHOLD = 0.8;
const AUDIO_THRESHOLD = 0.8;
const MAX_SWAPS = 3;

function uid(prefix) {
  return `${prefix}_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
}

function clamp(n, min, max) {
  return Math.max(min, Math.min(max, Number(n) || 0));
}

function simpleHash(text) {
  let h = 2166136261;
  for (let i = 0; i < text.length; i += 1) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

export function getProfile(profileId, familyId) {
  const row = db
    .prepare('SELECT * FROM profiles WHERE id = ? AND family_id = ? AND archived = 0')
    .get(profileId, familyId);
  return row || null;
}

export function getLevel(levelId) {
  return db.prepare('SELECT * FROM levels WHERE id = ?').get(levelId) || null;
}

export function getLevels() {
  return db.prepare('SELECT * FROM levels ORDER BY sort').all();
}

export function getProfileSettings(profileId) {
  const rows = db.prepare('SELECT key, value FROM profile_settings WHERE profile_id = ?').all(profileId);
  return Object.fromEntries(rows.map((r) => [r.key, r.value]));
}

function familySettings(familyId) {
  const rows = db.prepare('SELECT key, value FROM settings WHERE family_id = ?').all(familyId);
  return Object.fromEntries(rows.map((r) => [r.key, r.value]));
}

function flag(value) {
  return value === true || value === 1 || value === '1' || value === 'true' || value === 'on';
}

export function onlyEnglishEnabled(profile) {
  const ps = getProfileSettings(profile.id);
  if (ps.only_english !== undefined) return flag(ps.only_english);
  return flag(familySettings(profile.family_id).only_english);
}

export function browseLevelLimited(profile) {
  return flag(familySettings(profile.family_id).limit_level_browse);
}

export function restrictedContentIds(profileId) {
  return db
    .prepare('SELECT content_id FROM content_restrictions WHERE profile_id = ?')
    .all(profileId)
    .map((r) => r.content_id);
}

export function contentAllowedForProfile(profile, content) {
  if (!profile || !content) return true;
  if (content.status && content.status !== 'active') return false;
  if (onlyEnglishEnabled(profile) && !/en/i.test(String(content.language || ''))) return false;
  if (browseLevelLimited(profile) && Number(content.level_id || content.levelId || 0) > profile.current_level_id) return false;
  const restricted = restrictedContentIds(profile.id);
  return !restricted.includes(content.id || content.content_id);
}

export function getRules(profileId) {
  let rows = db.prepare('SELECT * FROM quota_rules WHERE profile_id = ?').all(profileId);
  if (rows.length === 0) {
    db.prepare(
      `INSERT INTO quota_rules (id, profile_id, media_type, daily_sec, session_sec, quiet_start, quiet_end,
       require_tasks_first, free_play_enabled) VALUES (?, ?, 'video', 1800, 900, '21:00', '07:00', 0, 1)`,
    ).run(uid('rule'), profileId);
    db.prepare(
      `INSERT INTO quota_rules (id, profile_id, media_type, daily_sec, session_sec, quiet_start, quiet_end,
       require_tasks_first, free_play_enabled) VALUES (?, ?, 'audio', 1200, 1200, '21:00', '07:00', 0, 1)`,
    ).run(uid('rule'), profileId);
    rows = db.prepare('SELECT * FROM quota_rules WHERE profile_id = ?').all(profileId);
  }
  return rows;
}

export function getRule(profileId, mediaType) {
  return getRules(profileId).find((r) => r.media_type === mediaType) || null;
}

export function quotaFor(profileId, mediaType, date = logicalDate()) {
  const rule = getRule(profileId, mediaType);
  const usage = db
    .prepare('SELECT * FROM quota_usage WHERE profile_id = ? AND usage_date = ? AND media_type = ?')
    .get(profileId, date, mediaType);
  const bonus = db
    .prepare(
      'SELECT COALESCE(SUM(extra_sec), 0) AS n FROM quota_overrides WHERE profile_id = ? AND usage_date = ? AND media_type = ?',
    )
    .get(profileId, date, mediaType).n;
  const used = usage?.used_sec || 0;
  const daily = rule?.daily_sec || 0;
  const session = rule?.session_sec || 0;
  const allowance = daily > 0 ? daily + bonus : 0;
  const remaining = daily > 0 ? Math.max(0, allowance - used) : -1;

  // 工作日/周末两套时段：优先用分日字段，没配则回退到旧字段。
  const weekend = isWeekend(date);
  const quietStart =
    (weekend ? rule?.weekend_quiet_start : rule?.weekday_quiet_start) || rule?.quiet_start || null;
  const quietEnd =
    (weekend ? rule?.weekend_quiet_end : rule?.weekday_quiet_end) || rule?.quiet_end || null;

  return {
    mediaType,
    dailySec: daily,
    sessionSec: session,
    usedSec: used,
    bonusSec: bonus,
    allowanceSec: allowance,
    remainingSec: remaining,
    unlimited: daily === 0,
    usedMin: Math.round((used / 60) * 10) / 10,
    remainingMin: remaining < 0 ? -1 : Math.round((remaining / 60) * 10) / 10,
    dailyMin: Math.round(daily / 60),
    sessionMin: Math.round(session / 60),
    quietStart,
    quietEnd,
    weekdayQuietStart: rule?.weekday_quiet_start || null,
    weekdayQuietEnd: rule?.weekday_quiet_end || null,
    weekendQuietStart: rule?.weekend_quiet_start || null,
    weekendQuietEnd: rule?.weekend_quiet_end || null,
    isWeekend: weekend,
    lockMode: rule?.lock_mode || 'hard',
    requireTasksFirst: Boolean(rule?.require_tasks_first),
    freePlayEnabled: Boolean(rule?.free_play_enabled),
    quietNow: quietStart || quietEnd ? inQuietHours(quietStart, quietEnd) : false,
    ruleId: rule?.id || null,
  };
}

export function quotaSnapshot(profileId, date = logicalDate()) {
  return {
    date,
    video: quotaFor(profileId, 'video', date),
    audio: quotaFor(profileId, 'audio', date),
  };
}

function pickCandidates(profileId, mediaType, role, levelId, targetSec, date, excludeIds) {
  const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(profileId);
  const where = ["c.type = ?", "c.status = 'active'", 'e.duration_sec > 0'];
  const params = [mediaType];
  if (profile && onlyEnglishEnabled(profile)) {
    where.push("lower(c.language) LIKE '%en%'");
  }
  if (profile && browseLevelLimited(profile)) {
    where.push('c.level_id <= ?');
    params.push(profile.current_level_id);
  }
  const restricted = restrictedContentIds(profileId);
  if (restricted.length > 0) {
    where.push(`c.id NOT IN (${restricted.map(() => '?').join(',')})`);
    params.push(...restricted);
  }
  const rows = db
    .prepare(
      `SELECT c.id AS content_id, c.title AS content_title, c.cover_url, c.level_id, c.content_role,
              c.language, c.category, e.id AS episode_id, e.title AS episode_title,
              e.duration_sec, e.cover_url AS episode_cover
       FROM contents c
       JOIN episodes e ON e.content_id = c.id AND e.status = 'active'
       WHERE ${where.join(' AND ')}
       ORDER BY c.level_id, e.sort`,
    )
    .all(...params);
  const recent = new Set(
    db
      .prepare(
        `SELECT DISTINCT t.content_id FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
         WHERE p.profile_id = ? AND p.plan_date >= ?`,
      )
      .all(profileId, addDays(date, -7))
      .map((r) => r.content_id),
  );
  const used = new Set(excludeIds || []);
  const withScore = rows.map((r) => {
    let score = 0;
    if (r.level_id === levelId) score += 0;
    else if (r.level_id < levelId) score += 8 + (levelId - r.level_id);
    else score += 30 + (r.level_id - levelId) * 2;
    if (r.content_role === role) score += 0;
    else if (role === 'core' && r.content_role === 'expand') score += 7;
    else if (role === 'expand' && r.content_role === 'core') score += 8;
    score += Math.abs(r.duration_sec - targetSec) / 45;
    if (recent.has(r.content_id)) score += 35;
    if (used.has(r.content_id)) score += 200;
    if (r.language !== 'zh') score += 1;
    score += (simpleHash(`${profileId}:${date}:${mediaType}:${r.episode_id}`) % 100) / 100;
    return { ...r, score };
  });
  withScore.sort((a, b) => a.score - b.score);
  return withScore;
}

function chooseEpisode(profileId, mediaType, role, levelId, targetSec, date, excludeIds) {
  const all = pickCandidates(profileId, mediaType, role, levelId, targetSec, date, excludeIds);
  let candidates = all.filter((r) => r.level_id <= levelId);
  if (candidates.length === 0) candidates = all;
  if (candidates.length === 0) return null;
  const chosen = candidates[0];
  let reason = `${chosen.content_role === 'core' ? '核心' : '拓展'}${mediaType === 'video' ? '动画' : '熏听'} · `;
  if (chosen.level_id === levelId) reason += '当前级别';
  else if (chosen.level_id < levelId) reason += '降低难度补充';
  else reason += '难度拓展';
  if (all.some((r) => r.score < chosen.score && r.content_id === chosen.content_id)) {
    reason += ' · 最近未重复';
  }
  return { ...chosen, reason };
}

function templateForLevel(levelId, date) {
  const weekend = isWeekend(date);
  const templates = db
    .prepare("SELECT * FROM plan_templates WHERE level_id = ? AND active = 1 ORDER BY CASE weekday_type WHEN 'all' THEN 1 WHEN ? THEN 0 ELSE 2 END")
    .all(levelId, weekend ? 'weekend' : 'weekday');
  if (templates.length === 0) return null;
  const template = templates[0];
  const items = db
    .prepare('SELECT * FROM plan_template_items WHERE template_id = ? ORDER BY sort, id')
    .all(template.id);
  return { template, items };
}

function createPlan(profile, date) {
  const planId = uid('plan');
  const now = nowIso();
  db.exec('BEGIN IMMEDIATE');
  try {
    const existing = db
      .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
      .get(profile.id, date);
    if (existing) {
      db.exec('COMMIT');
      return existing;
    }
    const setup = templateForLevel(profile.current_level_id, date);
    const stages = enabledStages(profile);
    db.prepare(
      `INSERT INTO daily_plans (id, profile_id, plan_date, level_id, status, generated_at, enabled_stages)
       VALUES (?, ?, ?, ?, 'pending', ?, ?)`,
    ).run(planId, profile.id, date, profile.current_level_id, now, JSON.stringify(stages));
    if (setup) {
      const usedContent = [];
      let sort = 10;
      for (const item of setup.items) {
        // 模板项对应「看」或「听」环节；环节被家长关掉就跳过。
        const stage = item.media_type === 'video' ? 'watch' : 'listen';
        if (!stages.includes(stage)) continue;
        const targetSec = Math.max(30, item.target_min * 60);
        for (let i = 0; i < Math.max(1, item.count); i += 1) {
          const chosen = chooseEpisode(
            profile.id,
            item.media_type,
            item.role,
            profile.current_level_id,
            targetSec,
            date,
            usedContent,
          );
          if (!chosen) break;
          usedContent.push(chosen.content_id);
          const taskTarget =
            item.media_type === 'video'
              ? chosen.duration_sec
              : Math.min(Math.max(30, item.target_min * 60), chosen.duration_sec);
          const titleSnap = `${chosen.content_title} · ${chosen.episode_title}`;
          db.prepare(
            `INSERT INTO daily_tasks (id, plan_id, media_type, role, content_id, episode_id,
              title_snapshot, cover_snapshot, target_sec, required, status, sort, reason, task_kind)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?)`,
          ).run(
            uid('task'),
            planId,
            item.media_type,
            item.role,
            chosen.content_id,
            chosen.episode_id,
            titleSnap,
            chosen.episode_cover || chosen.cover_url,
            taskTarget,
            item.required ? 1 : 0,
            sort,
            chosen.reason,
            item.media_type === 'video' ? 'watch' : 'listen',
          );
          sort += 10;
        }
      }

      // 「练」：词汇练习（必做，与看/听同等优先级）
      if (stages.includes('word')) {
        // 数量按当前阶段可用词数动态决定（官方 word_card_count 为 2–14，峰值 8–9）
        const picked = pickWordTaskForPlan(profile, wordCountForToday(profile));
        if (picked.length > 0) {
          db.prepare(
            `INSERT INTO daily_tasks (id, plan_id, media_type, role, content_id, episode_id,
              title_snapshot, cover_snapshot, target_sec, required, status, sort, reason, task_kind, word_count)
             VALUES (?, ?, 'video', 'core', NULL, NULL, ?, ?, 0, 1, 'pending', ?, ?, 'word', ?)`,
          ).run(
            uid('task'),
            planId,
            `词汇练习 · ${picked.length} 个词`,
            '',
            sort,
            picked.some((w) => w.reviewStage > 0) ? '包含今天需要复习的单词' : '当前级别的新单词',
            picked.length,
          );
          sort += 10;
        }
      }

      // 「说」：开口挑战（选做）
      if (stages.includes('speak')) {
        const target = pickSpeakTarget(profile);
        if (target) {
          db.prepare(
            `INSERT INTO daily_tasks (id, plan_id, media_type, role, content_id, episode_id,
              title_snapshot, cover_snapshot, target_sec, required, status, sort, reason, task_kind, pass_score, target_text)
             VALUES (?, ?, 'audio', 'expand', ?, ?, ?, ?, 0, 0, 'pending', ?, ?, 'speak', 60, ?)`,
          ).run(
            uid('task'),
            planId,
            target.contentId || null,
            target.episodeId || null,
            `开口挑战 · ${target.text}`,
            target.cover || '',
            sort,
            '跟着读一遍，录音会自动打分',
            target.text || '',
          );
          sort += 10;
        }
      }
    }
    db.exec('COMMIT');
  } catch (error) {
    db.exec('ROLLBACK');
    throw error;
  }
  return db.prepare('SELECT * FROM daily_plans WHERE id = ?').get(planId);
}

/** 今日启用的环节，默认 看/听/练 开，说 开。 */
const DEFAULT_STAGES = ['watch', 'listen', 'word', 'speak'];
export const ALL_STAGES = DEFAULT_STAGES;

export function enabledStages(profile) {
  const ps = getProfileSettings(profile.id);
  const raw = ps.daily_stages || familySettings(profile.family_id).daily_stages;
  if (!raw) return [...DEFAULT_STAGES];
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [...DEFAULT_STAGES];
    return parsed.filter((s) => DEFAULT_STAGES.includes(s));
  } catch {
    return [...DEFAULT_STAGES];
  }
}

/**
 * 挑今天的词汇任务。
 *
 * 与官方对齐的三点（数据源：`5_stations.csv` / `4_word_cards.csv`）：
 *  1. **数量动态**：官方 `word_card_count` 在 2–14 之间，峰值 8–9。
 *     这里根据当前级别当天可用词数决定，而不是写死 5。
 *  2. **阶段归属用多对多**：一个词可能在多个阶段都要学，
 *     只看 `w.level_id` 会漏掉高阶阶段的词。
 *  3. **核心词优先**：官方给 2151 条词打了 `core_flag=2`，
 *     我们在 `words.category` 里存了「核心」标记，优先挑这些。
 */
function pickWordTaskForPlan(profile, count) {
  // 避免 learning.js 与 words.js 循环依赖，这里直接用 SQL 取。
  const today = logicalDate();

  // 待复习的优先（间隔重复到期），不限级别
  const due = db
    .prepare(
      `SELECT w.id, w.text, w.meaning, COALESCE(p.review_stage, 0) AS reviewStage
       FROM words w
       JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
       WHERE w.family_id = ? AND w.status = 'active' AND p.mastered = 0
         AND p.next_review_date IS NOT NULL AND p.next_review_date <= ?
       ORDER BY p.next_review_date LIMIT ?`,
    )
    .all(profile.id, profile.family_id, today, count);
  if (due.length >= count) return due;

  const exclude = due.map((w) => w.id);
  const remaining = count - due.length;

  // 新词：优先「属于当前阶段」且「核心词」的，其次是本阶段普通词。
  // 兼容没有 word_levels 记录的词（手动新增）：回退到 w.level_id 比较。
  const fresh = db
    .prepare(
      `SELECT w.id, w.text, w.meaning, 0 AS reviewStage
       FROM words w
       LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
       WHERE w.family_id = ? AND w.status = 'active' AND p.word_id IS NULL
         AND (
           EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)
           OR (w.level_id <= ? AND NOT EXISTS (SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id))
         )
         ${exclude.length ? `AND w.id NOT IN (${exclude.map(() => '?').join(',')})` : ''}
       ORDER BY
         CASE WHEN w.category LIKE '%核心%' THEN 0 ELSE 1 END,
         w.text
       LIMIT ?`,
    )
    .all(
      profile.id,
      profile.family_id,
      profile.current_level_id,
      profile.current_level_id,
      ...exclude,
      remaining,
    );
  return [...due, ...fresh];
}

/**
 * 当天该学多少个词。
 *
 * 官方 `word_card_count` 分布：6–10 占绝大多数，峰值 8–9，范围 2–14。
 * 我们按「当前阶段可用的新词数」估算：
 *   - 新阶段刚开始、词很少时取小值（至少 3）
 *   - 词充足时取 8（官方峰值区间）
 * 一天最多不超过 10，避免孩子负担过重。
 */
function wordCountForToday(profile) {
  const available = db
    .prepare(
      `SELECT COUNT(1) AS n FROM words w
       LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
       WHERE w.family_id = ? AND w.status = 'active' AND p.word_id IS NULL
         AND (
           EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)
           OR (w.level_id <= ? AND NOT EXISTS (SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id))
         )`,
    )
    .get(profile.id, profile.family_id, profile.current_level_id, profile.current_level_id).n;

  if (available <= 3) return Math.max(1, available);
  if (available <= 6) return available;
  return Math.min(10, 8);
}

function pickSpeakTarget(profile) {
  const today = logicalDate();
  // 优先今日已学的词
  const word = db
    .prepare(
      `SELECT w.*, 1 AS priority FROM word_progress p
       JOIN words w ON w.id = p.word_id AND w.status = 'active'
       WHERE p.profile_id = ? AND date(p.last_seen_at) = ?
       ORDER BY p.last_seen_at DESC LIMIT 1`,
    )
    .get(profile.id, today);
  if (word) {
    return {
      text: word.text,
      contentId: word.content_id,
      episodeId: word.episode_id,
      cover: word.image_url,
    };
  }
  // 否则取当前级别任意一个词
  const fallback = db
    .prepare(
      `SELECT * FROM words WHERE family_id = ? AND status = 'active' AND level_id <= ?
       ORDER BY level_id DESC, text LIMIT 1`,
    )
    .get(profile.family_id, profile.current_level_id);
  if (!fallback) return null;
  return {
    text: fallback.text,
    contentId: fallback.content_id,
    episodeId: fallback.episode_id,
    cover: fallback.image_url,
  };
}

export function ensurePlan(profile, date = logicalDate()) {
  let plan = db
    .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
    .get(profile.id, date);
  if (!plan) plan = createPlan(profile, date);
  return plan;
}

export function serializeTask(row) {
  if (!row) return null;
  const progressPct = row.target_sec > 0 ? Math.min(100, Math.round((row.progress_sec / row.target_sec) * 100)) : 0;
  return {
    id: row.id,
    mediaType: row.media_type,
    taskKind: row.task_kind || (row.media_type === 'video' ? 'watch' : row.media_type === 'audio' ? 'listen' : row.media_type),
    role: row.role,
    contentId: row.content_id,
    episodeId: row.episode_id,
    title: row.title_snapshot,
    coverUrl: row.cover_snapshot,
    targetSec: row.target_sec,
    wordCount: row.word_count || 0,
    passScore: row.pass_score || 60,
    // B1：「说」任务的目标句子，前端据此直接定位到词卡
    targetWord: row.target_text || '',
    required: Boolean(row.required),
    status: row.status,
    completedAt: row.completed_at,
    completedBy: row.completed_by,
    swapCount: row.swap_count,
    canSwap: row.status !== 'completed' && row.swap_count < MAX_SWAPS,
    progressSec: row.progress_sec,
    progressPct,
    repeatCount: row.repeat_count,
    sort: row.sort,
    reason: row.reason,
  };
}

export function serializePlan(plan) {
  if (!plan) return null;
  const tasks = db
    .prepare('SELECT * FROM daily_tasks WHERE plan_id = ? ORDER BY sort, id')
    .all(plan.id)
    .map(serializeTask);
  const required = tasks.filter((t) => t.required);
  const requiredDone = required.filter((t) => t.status === 'completed').length;
  return {
    id: plan.id,
    profileId: plan.profile_id,
    date: plan.plan_date,
    levelId: plan.level_id,
    level: getLevel(plan.level_id),
    status: plan.status,
    tasks,
    requiredCount: required.length,
    requiredDone,
    totalCount: tasks.length,
    completedCount: tasks.filter((t) => t.status === 'completed').length,
    progressPct: required.length ? Math.round((requiredDone / required.length) * 100) : 0,
    generatedAt: plan.generated_at,
    completedAt: plan.completed_at,
    enabledStages: plan.enabled_stages ? safeJsonArray(plan.enabled_stages) : [...DEFAULT_STAGES],
  };
}

function safeJsonArray(text) {
  try {
    const parsed = JSON.parse(text);
    return Array.isArray(parsed) ? parsed : [...DEFAULT_STAGES];
  } catch {
    return [...DEFAULT_STAGES];
  }
}

export function getPlan(profile, date = logicalDate()) {
  const plan = ensurePlan(profile, date);
  return serializePlan(plan);
}

function awardStar(profileId, reason, refId, amount = 1) {
  const result = db
    .prepare(
      `INSERT OR IGNORE INTO star_ledger (id, profile_id, reason, ref_id, amount, created_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
    )
    .run(uid('star'), profileId, reason, refId, amount, nowIso());
  if (result.changes > 0) {
    db.prepare('UPDATE profiles SET stars = stars + ?, updated_at = ? WHERE id = ?').run(amount, nowIso(), profileId);
  }
}

export function refreshPlanStatus(planId) {
  const plan = db.prepare('SELECT * FROM daily_plans WHERE id = ?').get(planId);
  if (!plan) return null;
  const tasks = db.prepare('SELECT * FROM daily_tasks WHERE plan_id = ?').all(planId);
  const required = tasks.filter((t) => t.required);
  const done = required.filter((t) => t.status === 'completed').length;
  let status = 'pending';
  if (done > 0) status = 'in_progress';
  if (required.length > 0 && done === required.length) status = 'completed';
  if (tasks.length > 0 && tasks.every((t) => t.status === 'skipped')) status = 'expired';
  const completedAt = status === 'completed' ? plan.completed_at || nowIso() : null;
  db.prepare('UPDATE daily_plans SET status = ?, completed_at = ? WHERE id = ?').run(status, completedAt, planId);
  if (status === 'completed' && !plan.rewarded) {
    db.prepare('UPDATE daily_plans SET rewarded = 1 WHERE id = ?').run(planId);
    awardStar(plan.profile_id, 'daily_plan', planId, 2);
    // 与官方对齐：官方只按「每条内容 3 币」发币，计划全部完成不额外给币。
    // （原来这里给 10 币，会让孩子的收入远高于官方节奏，扭蛋机经济失衡。）
    // 经验仍然保留：它驱动成长树，与金币是两套独立体系。
    try {
      grantGrowthExp(plan.profile_id, 20, 'daily_plan', planId);
    } catch {
      /* 经验失败不影响计划状态 */
    }
  }
  return { status, done, required: required.length };
}

export function markTaskCompleted(taskId, completedBy = 'system') {
  const task = db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(taskId);
  if (!task) return null;
  if (task.status !== 'completed') {
    db.prepare(
      `UPDATE daily_tasks SET status = 'completed', completed_at = ?, completed_by = ?, progress_sec = target_sec
       WHERE id = ? AND status != 'completed'`,
    ).run(nowIso(), completedBy, taskId);
    const updated = db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(taskId);
    if (!updated.star_awarded) {
      db.prepare('UPDATE daily_tasks SET star_awarded = 1 WHERE id = ?').run(taskId);
      awardStar(updated_plan_owner(taskId), 'task', taskId, 1);
    }
    refreshPlanStatus(task.plan_id);
    const ownerId = updated_plan_owner(taskId);
    maybeTriggerChallenge(ownerId);
    // 阶段 3：完成任务得成长经验（直接写表，避免与 growth.js 循环依赖）
    try {
      grantGrowthExp(ownerId, 10, 'task', taskId);
    } catch {
      /* 经验失败不影响任务完成 */
    }
    // 修复：任务完成时立即检查徽章。
    // 之前徽章只在「成长小屋」页检查，孩子完成任务后回今日页
    // 根本看不到解锁弹窗，必须特地进小屋才会弹——互动等于白做。
    // 具体检查放在路由层调 resolveNewBadges，因为它是异步的
    // （需要动态 import growth.js 避开循环依赖）。
    // 与官方对齐：官方播放表里每条内容固定 3 金币（`本条金币` 列），
    // 不区分看/听/练/说。这里保持 3，与官方一致。
    try {
      grantGrowthCoins(ownerId, 3, 'task', taskId);
    } catch {
      /* 币失败不影响任务完成 */
    }
  }
  return serializeTask(db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(taskId));
}

/**
 * 任务/计划完成后检查新徽章。
 *
 * 为什么用动态 import：
 * 避开 growth.js ↔ learning.js 的潜在循环依赖——
 * growth.js 的 addCoins 未来可能回调 learning 的验证逻辑。
 *
 * 失败静默返回空数组，不影响任务完成主流程。
 */
export async function resolveNewBadges(profileId) {
  try {
    const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(profileId);
    if (!profile) return [];
    const growth = await import('./growth.js');
    const stats = {
      // 注意：必须按 profile 过滤。
      // 之前漏了 WHERE，统计的是全家的任务数，导致「完成首个任务」
      // 这类徽章条件在别的孩子身上就提前满足了。
      totalTasksDone: db
        .prepare(
          `SELECT COUNT(*) AS n FROM daily_tasks t
           JOIN daily_plans p ON p.id = t.plan_id
           WHERE p.profile_id = ? AND t.status = 'completed'`,
        )
        .get(profileId).n,
      streak: streakFor(profileId),
      masteredWords: db
        .prepare('SELECT COUNT(*) AS n FROM word_progress WHERE profile_id = ? AND mastered = 1')
        .get(profileId).n,
      recordings: db
        .prepare('SELECT COUNT(*) AS n FROM recordings WHERE profile_id = ?')
        .get(profileId).n,
    };
    return growth.checkAutoBadges(profile, stats) || [];
  } catch {
    return [];
  }
}

/**
 * 阶段 3：加成长经验。
 * 写在 learning.js 里而不是 import growth.js，
 * 是为了避开 growth.js → db.js → learning.js 的依赖循环。
 */
const EXP_PER_LEVEL = 100;
const MAX_TREE_LEVEL = 20;

export function grantGrowthExp(profileId, amount, reason, refId) {
  if (!amount || amount <= 0) return null;
  const key = `${logicalDate()}::${refId}`;
  const exists = db
    .prepare('SELECT id FROM coin_ledger WHERE profile_id = ? AND reason = ? AND ref_id = ?')
    .get(profileId, `exp_${reason}`, key);
  if (exists) return null;

  // 没有房子就建一个
  let house = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  if (!house) {
    db.prepare(
      'INSERT INTO growth_house (profile_id, tree_level, tree_exp, coins, decoration, updated_at) VALUES (?, 1, 0, 0, ?, ?)',
    ).run(profileId, '', nowIso());
    house = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  }

  const newExp = house.tree_exp + amount;
  const newLevel = Math.min(MAX_TREE_LEVEL, Math.floor(newExp / EXP_PER_LEVEL) + 1);
  db.prepare('UPDATE growth_house SET tree_exp = ?, tree_level = ?, updated_at = ? WHERE profile_id = ?').run(
    newExp,
    newLevel,
    nowIso(),
    profileId,
  );
  db.prepare(
    'INSERT INTO coin_ledger (id, profile_id, reason, ref_id, amount, created_at) VALUES (?, ?, ?, ?, ?, ?)',
  ).run(uid('exp'), profileId, `exp_${reason}`, key, amount, nowIso());

  return { exp: newExp, level: newLevel, levelUp: newLevel > house.tree_level };
}

/**
 * 阶段 3（修复）：加成长币。
 *
 * 之前 growth.js 里定义了 addCoins，但全项目没有任何地方调用，
 * 导致孩子学完一天币还是 0，扭蛋机永久禁用。
 * 这里按同样的「直接写表 + 每日去重」写法补一份，供 learning.js 内部调用。
 *
 * 去重键与经验共用 coin_ledger 表，但 reason 前缀不同（coin_  vs  exp_），
 * 所以同一个任务可以同时拿经验 + 币，不会互相挡住。
 */
export function grantGrowthCoins(profileId, amount, reason, refId) {
  if (!amount || amount <= 0) return null;
  const key = `${logicalDate()}::${refId}`;
  const exists = db
    .prepare('SELECT id FROM coin_ledger WHERE profile_id = ? AND reason = ? AND ref_id = ?')
    .get(profileId, `coin_${reason}`, key);
  if (exists) return null;

  // 没有房子就建一个
  let house = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  if (!house) {
    db.prepare(
      'INSERT INTO growth_house (profile_id, tree_level, tree_exp, coins, decoration, updated_at) VALUES (?, 1, 0, 0, ?, ?)',
    ).run(profileId, '', nowIso());
    house = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  }

  db.prepare('UPDATE growth_house SET coins = coins + ?, updated_at = ? WHERE profile_id = ?').run(
    amount,
    nowIso(),
    profileId,
  );
  db.prepare(
    'INSERT INTO coin_ledger (id, profile_id, reason, ref_id, amount, created_at) VALUES (?, ?, ?, ?, ?, ?)',
  ).run(uid('coin'), profileId, `coin_${reason}`, key, amount, nowIso());

  const after = db.prepare('SELECT coins FROM growth_house WHERE profile_id = ?').get(profileId);
  return { coins: after?.coins || 0, gained: amount };
}

/** 完成任何任务后检查一次是否达成晋级条件；插入失败（已存在）默默忽略。 */
export function maybeTriggerChallenge(profileId) {
  const profile = db.prepare('SELECT * FROM profiles WHERE id = ? AND archived = 0').get(profileId);
  if (!profile) return null;
  if (profile.current_level_id >= 24) return null;

  const existing = db
    .prepare("SELECT 1 AS x FROM level_challenges WHERE profile_id = ? AND status = 'pending'")
    .get(profileId);
  if (existing) return null;

  const progress = levelProgress(profileId, profile.current_level_id);
  if (!progress || progress.percent < 100) return null;

  const tried = db
    .prepare('SELECT 1 AS x FROM level_challenges WHERE profile_id = ? AND from_level_id = ?')
    .get(profileId, profile.current_level_id);
  if (tried) return null;

  try {
    db.prepare(
      `INSERT INTO level_challenges (id, profile_id, from_level_id, to_level_id, status, trigger_reason, created_at)
       VALUES (?, ?, ?, ?, 'pending', ?, ?)`,
    ).run(
      uid('chal'),
      profileId,
      profile.current_level_id,
      profile.current_level_id + 1,
      `核心内容已看满 3 遍（${progress.percent}%）`,
      nowIso(),
    );
  } catch {
    return null;
  }
  return pendingChallengeFor(profile);
}

function updated_plan_owner(taskId) {
  return db
    .prepare('SELECT p.profile_id FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id WHERE t.id = ?')
    .get(taskId).profile_id;
}

export function swapTask(taskId, profile) {
  const task = db
    .prepare(
      `SELECT t.*, p.plan_date, p.level_id FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
       WHERE t.id = ? AND p.profile_id = ?`,
    )
    .get(taskId, profile.id);
  if (!task) return { error: 'NOT_FOUND' };
  if (task.plan_date !== logicalDate()) return { error: 'ONLY_TODAY' };
  if (task.status === 'completed') return { error: 'ALREADY_COMPLETED' };
  if (task.swap_count >= MAX_SWAPS) return { error: 'SWAP_LIMIT' };
  const used = db
    .prepare('SELECT content_id FROM daily_tasks WHERE plan_id = ?')
    .all(task.plan_id)
    .map((r) => r.content_id);
  const chosen = chooseEpisode(
    profile.id,
    task.media_type,
    task.role,
    profile.current_level_id,
    task.target_sec,
    task.plan_date,
    used,
  );
  if (!chosen) return { error: 'NO_ALTERNATIVE' };
  const taskTarget =
    task.media_type === 'video'
      ? chosen.duration_sec
      : Math.min(Math.max(30, task.target_sec), chosen.duration_sec);
  db.prepare(
    `UPDATE daily_tasks SET content_id = ?, episode_id = ?, title_snapshot = ?, cover_snapshot = ?,
      target_sec = ?, progress_sec = 0, status = 'pending', completed_at = NULL, completed_by = NULL,
      swap_count = swap_count + 1, reason = ? WHERE id = ?`,
  ).run(
    chosen.content_id,
    chosen.episode_id,
    `${chosen.content_title} · ${chosen.episode_title}`,
    chosen.episode_cover || chosen.cover_url,
    taskTarget,
    chosen.reason,
    task.id,
  );
  refreshPlanStatus(task.plan_id);
  return { task: serializeTask(db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(task.id)) };
}

export function getEpisodeForPlay(episodeId) {
  return db
    .prepare(
      `SELECT e.*, c.id AS content_id, c.title AS content_title, c.type, c.cover_url AS content_cover, c.level_id,
              c.content_role, c.language, c.category, c.status AS content_status, c.family_id,
              c.description AS content_description
       FROM episodes e JOIN contents c ON c.id = e.content_id WHERE e.id = ?`,
    )
    .get(episodeId);
}

export function checkPlayback(profile, episodeId, taskId, mediaTypeOverride) {
  const ep = getEpisodeForPlay(episodeId);
  if (!ep || ep.status !== 'active' || ep.content_status !== 'active') {
    return { error: 'CONTENT_UNAVAILABLE', status: 404, message: '内容已下架或不可播放' };
  }
  if (!contentAllowedForProfile(profile, ep)) {
    return { error: 'CONTENT_RESTRICTED', status: 403, message: '这条内容当前被家长限制，换一个试试吧' };
  }
  const mediaType = episode_type(ep);
  if (mediaTypeOverride && mediaTypeOverride !== mediaType) {
    return { error: 'MEDIA_TYPE_MISMATCH', status: 400, message: '播放类型不匹配' };
  }
  const rule = getRule(profile.id, mediaType);
  if (!rule) return { error: 'RULE_MISSING', status: 500, message: '缺少家长规则' };
  const quota = quotaFor(profile.id, mediaType);
  if (quota.quietNow) {
    return {
      error: 'QUIET_HOURS',
      status: 403,
      message: `现在是休息时段，${quota.quietEnd} 之后再来吧`,
      quota,
    };
  }
  if (!quota.unlimited && quota.remainingSec <= 0) {
    // 「播完本集再锁」：额度已满时仍允许开最后一集，只是不再计时。
    if (quota.lockMode === 'finish_episode') {
      return {
        episode: ep,
        mediaType,
        quota,
        rule,
        task: taskId ? db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(taskId) : null,
        softLock: true,
        lockAfterEpisode: true,
        message: '额度已用完，这一集可以看完，之后就要休息了',
      };
    }
    return {
      error: 'QUOTA_EXHAUSTED',
      status: 403,
      message: mediaType === 'video' ? '今天的视频时间用完了' : '今天的音频时间用完了',
      quota,
    };
  }
  const openRequired = db
    .prepare(
      `SELECT t.id, t.title_snapshot FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
       WHERE p.profile_id = ? AND p.plan_date = ? AND t.required = 1 AND t.status != 'completed'`,
    )
    .all(profile.id, logicalDate());
  if (rule.require_tasks_first && openRequired.length > 0) {
    if (!taskId || !openRequired.some((t) => t.id === taskId)) {
      return {
        error: 'TASKS_REQUIRED',
        status: 403,
        message: '先完成今天的计划，再自由观看',
        openTasks: openRequired,
      };
    }
  }
  if (!rule.free_play_enabled && !taskId) {
    return { error: 'FREE_PLAY_DISABLED', status: 403, message: '自由播放已关闭，请从今日计划进入' };
  }
  return {
    episode: ep,
    mediaType,
    quota,
    rule,
    task: taskId ? db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(taskId) : null,
  };
}

function episode_type(ep) {
  if (ep.type) return ep.type;
  return ep.media_type || 'video';
}

/**
 * 阶段 5 · D8：并发播放上限。
 *
 * 场景：孩子在电视上看，家长手机上也开着，客厅平板又点开一集 ——
 * 三路同时消耗额度，额度算得准但体验很怪。这里把同一孩子同时在播的
 * 会话数限制住（默认 1，家长可按需调大）。
 *
 * 「在播」的判定：status = 'active' 且最近心跳在 STALE_SEC 以内。
 * 心跳超时的会话算尸体，不占名额（否则断电/关页面后永远卡住）。
 *
 * @returns {Array} 活跃会话列表（含 deviceId / episodeId / 心跳时间）
 */
export const CONCURRENT_STALE_SEC = 120;

export function activeSessions(profileId, staleSec = CONCURRENT_STALE_SEC) {
  // last_heartbeat_at 是 ISO 字符串，直接和阈值比字符串即可（同格式同时区）
  const cutoff = new Date(Date.now() - staleSec * 1000).toISOString();
  return db
    .prepare(
      `SELECT * FROM play_sessions
       WHERE profile_id = ? AND status = 'active' AND last_heartbeat_at >= ?
       ORDER BY started_at`,
    )
    .all(profileId, cutoff);
}

/** 读取家庭的并发上限；非法值回退到默认值。
 *
 * 默认 2 而不是 1：家里常见「孩子设备 + 家长手机/平板」同时在用，
 * 限 1 会让家长自己在旁边想看一眼就被拦，体验很差。
 * 真正的防滥用靠额度（quota_rules），并发上限只防「多台设备同时刷」。
 */
export function concurrentLimitFor(familyId) {
  try {
    const row = db
      .prepare("SELECT value FROM settings WHERE family_id = ? AND key = 'max_concurrent_play'")
      .get(familyId);
    const value = Number(row?.value);
    if (Number.isFinite(value) && value >= 1 && value <= 5) return Math.floor(value);
  } catch {
    /* 读不到就用默认值 */
  }
  return 2;
}

/**
 * 判断能否开新的播放会话。
 * 同一设备重复开新会话不算超限（切换剧集时会先结束旧的，但旧的可能
 * 还没到心跳超时，所以按 deviceId 去重，避免用户被自己拦住）。
 */
export function checkConcurrent(profileId, familyId, deviceId) {
  const limit = concurrentLimitFor(familyId);
  const active = activeSessions(profileId);
  const others = deviceId ? active.filter((s) => s.device_id !== deviceId) : active;
  return {
    limit,
    activeCount: active.length,
    allowed: others.length < limit,
    sessions: active.map((s) => ({
      id: s.id,
      deviceId: s.device_id || '',
      episodeId: s.episode_id,
      startedAt: s.started_at,
      lastHeartbeatAt: s.last_heartbeat_at,
    })),
  };
}

export function createSession(profile, episodeId, taskId, deviceId) {
  const ep = getEpisodeForPlay(episodeId);
  if (!ep) return null;
  const id = uid('sess');
  db.prepare(
    `INSERT INTO play_sessions (id, profile_id, device_id, episode_id, task_id, media_type, started_at,
       last_heartbeat_at, usage_date)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(id, profile.id, deviceId || null, episodeId, taskId || null, episode_type(ep), nowIso(), nowIso(), logicalDate());
  return db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(id);
}

export function heartbeat(sessionId, profile, body) {
  const session = db
    .prepare('SELECT * FROM play_sessions WHERE id = ? AND profile_id = ?')
    .get(sessionId, profile.id);
  if (!session) return { error: 'SESSION_NOT_FOUND' };
  const seq = Number(body.seq || 0);
  if (seq > 0 && seq <= session.last_seq) {
    return {
      duplicate: true,
      session: serializeSession(session),
      quota: quotaFor(profile.id, session.media_type),
    };
  }
  if (session.status !== 'active') {
    return {
      session: serializeSession(session),
      quota: quotaFor(profile.id, session.media_type),
      locked: session.status === 'locked',
      lockReason: session.locked_reason,
    };
  }
  const ep = getEpisodeForPlay(session.episode_id);
  if (!ep || ep.status !== 'active' || ep.content_status !== 'active') {
    return { error: 'CONTENT_UNAVAILABLE' };
  }
  const state = body.state || 'playing';
  const playedSec = body.playedSec ?? body.played_sec;
  const requested = clamp(playedSec, 0, 20);
  const quota = quotaFor(profile.id, session.media_type);
  if (quota.quietNow) {
    db.prepare("UPDATE play_sessions SET status = 'locked', locked_reason = 'QUIET_HOURS' WHERE id = ?").run(session.id);
    return { locked: true, lockReason: 'QUIET_HOURS', quota, session: serializeSession({ ...session, status: 'locked' }) };
  }
  if (!quota.unlimited && quota.remainingSec <= 0 && requested > 0) {
    // 「播完本集再锁」：不强行终止，只告诉客户端这是最后一段。
    if (quota.lockMode === 'finish_episode') {
      db.prepare("UPDATE play_sessions SET status = 'locked', locked_reason = 'FINISH_EPISODE' WHERE id = ?").run(
        session.id,
      );
      return {
        locked: false,
        softLock: true,
        lockAfterEpisode: true,
        lockReason: 'QUOTA_EXHAUSTED',
        message: '额度已用完，看完这一集就休息吧',
        quota,
        session: serializeSession({ ...session, status: 'locked', locked_reason: 'FINISH_EPISODE' }),
      };
    }
    db.prepare("UPDATE play_sessions SET status = 'locked', locked_reason = 'QUOTA_EXHAUSTED' WHERE id = ?").run(
      session.id,
    );
    return {
      locked: true,
      lockReason: 'QUOTA_EXHAUSTED',
      quota,
      session: serializeSession({ ...session, status: 'locked' }),
    };
  }
  let applied = requested;
  let softLock = false;
  if (!quota.unlimited) applied = Math.min(applied, quota.remainingSec);
  const rule = getRule(profile.id, session.media_type);
  const sessionLimit = (rule?.session_sec || 0) + (session.limit_bonus_sec || 0);
  if (sessionLimit > 0 && session.effective_sec + applied > sessionLimit) {
    applied = Math.max(0, sessionLimit - session.effective_sec);
    if (quota.lockMode === 'finish_episode') {
      db.prepare("UPDATE play_sessions SET status = 'locked', locked_reason = 'FINISH_EPISODE' WHERE id = ?").run(
        session.id,
      );
      softLock = true;
    } else {
      db.prepare("UPDATE play_sessions SET status = 'locked', locked_reason = 'SESSION_LIMIT' WHERE id = ?").run(
        session.id,
      );
    }
  }
  const now = nowIso();
  const position = Math.max(0, Number(body.positionSec ?? body.position_sec ?? session.position_sec ?? 0));
  db.prepare(
    `UPDATE play_sessions SET effective_sec = effective_sec + ?, position_sec = ?, last_heartbeat_at = ?,
      last_seq = ?, status = CASE WHEN status = 'active' THEN 'active' ELSE status END,
      ended_at = CASE WHEN ? = 'ended' THEN ? ELSE ended_at END
     WHERE id = ?`,
  ).run(applied, position, now, seq || session.last_seq, state, now, session.id);
  if (applied > 0) {
    db.prepare(
      `INSERT INTO quota_usage (profile_id, usage_date, media_type, used_sec) VALUES (?, ?, ?, ?)
       ON CONFLICT(profile_id, usage_date, media_type) DO UPDATE SET used_sec = used_sec + excluded.used_sec`,
    ).run(profile.id, logicalDate(), session.media_type, applied);
    db.prepare(
      `INSERT INTO watch_progress (profile_id, episode_id, position_sec, duration_sec, completed, updated_at)
       VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(profile_id, episode_id) DO UPDATE SET
         position_sec = excluded.position_sec,
         duration_sec = excluded.duration_sec,
         completed = CASE WHEN excluded.completed = 1 THEN 1 ELSE watch_progress.completed END,
         updated_at = excluded.updated_at`,
    ).run(
      profile.id,
      session.episode_id,
      position,
      ep.duration_sec,
      position >= ep.duration_sec * 0.95 ? 1 : 0,
      now,
    );
    db.prepare(
      `INSERT INTO history (profile_id, episode_id, position_sec, updated_at) VALUES (?, ?, ?, ?)
       ON CONFLICT(profile_id, episode_id) DO UPDATE SET position_sec = excluded.position_sec, updated_at = excluded.updated_at`,
    ).run(profile.id, session.episode_id, position, now);
  }

  let task = null;
  if (session.task_id) {
    task = db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(session.task_id);
    if (task && task.episode_id === session.episode_id && task.status !== 'completed' && applied > 0) {
      const progress = Math.min(task.target_sec, task.progress_sec + applied);
      db.prepare(
        "UPDATE daily_tasks SET progress_sec = ?, status = CASE WHEN status = 'pending' THEN 'in_progress' ELSE status END WHERE id = ?",
      ).run(progress, task.id);
      const threshold = task.media_type === 'video' ? VIDEO_THRESHOLD : AUDIO_THRESHOLD;
      if (task.target_sec > 0 && progress >= task.target_sec * threshold) {
        markTaskCompleted(task.id, 'playback');
      }
      task = db.prepare('SELECT * FROM daily_tasks WHERE id = ?').get(task.id);
    }
  }

  const updatedSession = db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(session.id);
  if (!updatedSession.completion_counted && updatedSession.effective_sec >= ep.duration_sec * 0.8) {
    db.prepare('UPDATE play_sessions SET completion_counted = 1 WHERE id = ?').run(session.id);
    db.prepare(
      `INSERT INTO content_progress (profile_id, content_id, view_count, last_viewed_at)
       VALUES (?, ?, 1, ?)
       ON CONFLICT(profile_id, content_id) DO UPDATE SET
         view_count = content_progress.view_count + 1, last_viewed_at = excluded.last_viewed_at`,
    ).run(profile.id, ep.content_id, now);
  }

  const current = db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(session.id);
  const finalQuota = quotaFor(profile.id, session.media_type);
  const isSoftLock = current.locked_reason === 'FINISH_EPISODE' || softLock;
  // 软锁不阻止播放，只提示「看完这集就休息」。
  const locked =
    !isSoftLock && (current.status === 'locked' || (!finalQuota.unlimited && finalQuota.remainingSec <= 0));
  return {
    session: serializeSession(current),
    quota: finalQuota,
    task: task ? serializeTask(task) : null,
    locked,
    softLock: isSoftLock,
    lockAfterEpisode: isSoftLock,
    lockReason: isSoftLock ? 'QUOTA_EXHAUSTED' : current.locked_reason || (locked ? 'QUOTA_EXHAUSTED' : null),
    message: isSoftLock ? '额度已用完，看完这一集就休息吧' : null,
  };
}

export function serializeSession(row) {
  if (!row) return null;
  return {
    id: row.id,
    profileId: row.profile_id,
    episodeId: row.episode_id,
    taskId: row.task_id,
    mediaType: row.media_type,
    startedAt: row.started_at,
    effectiveSec: row.effective_sec,
    positionSec: row.position_sec,
    status: row.status,
    lockReason: row.locked_reason,
    limitBonusSec: row.limit_bonus_sec || 0,
    usageDate: row.usage_date,
  };
}

export function endSession(sessionId, profile, body = {}) {
  const session = db
    .prepare('SELECT * FROM play_sessions WHERE id = ? AND profile_id = ?')
    .get(sessionId, profile.id);
  if (!session) return null;
  let final = session;
  if (session.status === 'active' && Number(body.playedSec ?? body.played_sec ?? 0) > 0) {
    const result = heartbeat(sessionId, profile, { ...body, state: 'ended', seq: body.seq });
    if (!result.error) final = db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(sessionId);
  }
  db.prepare("UPDATE play_sessions SET status = CASE WHEN status = 'locked' THEN 'locked' ELSE 'ended' END, ended_at = ? WHERE id = ?").run(
    nowIso(),
    sessionId,
  );
  return serializeSession(db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(sessionId));
}

export function quotaOverride(profileId, mediaType, minutes, reason, createdBy) {
  const extra = clamp(minutes, 1, 120) * 60;
  db.prepare(
    `INSERT INTO quota_overrides (id, profile_id, usage_date, media_type, extra_sec, reason, created_by, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(uid('bonus'), profileId, logicalDate(), mediaType, extra, reason || '家长加时', createdBy, nowIso());
  return quotaFor(profileId, mediaType);
}

export function levelProgress(profileId, levelId) {
  const level = getLevel(levelId);
  if (!level) return null;
  const core = db
    .prepare(
      `SELECT c.id, c.title, c.cover_url,
         (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count
       FROM contents c
       WHERE c.level_id = ? AND c.content_role = 'core' AND c.status = 'active'
       ORDER BY c.created_at`,
    )
    .all(levelId);
  const targetViews = core.length * 3;
  if (targetViews === 0) {
    return { level, coreCount: 0, targetViews: 0, views: 0, percent: 0, items: [] };
  }
  const rows = db
    .prepare(
      `SELECT content_id, view_count FROM content_progress WHERE profile_id = ? AND content_id IN (${core
        .map(() => '?')
        .join(',')})`,
    )
    .all(profileId, ...core.map((c) => c.id));
  const viewMap = new Map(rows.map((r) => [r.content_id, r.view_count]));
  // 核心三遍：每个内容封顶 3 次，避免一个内容反复看把进度刷满
  const items = core.map((c) => {
    const raw = viewMap.get(c.id) || 0;
    const capped = Math.min(3, raw);
    return {
      contentId: c.id,
      title: c.title,
      coverUrl: c.cover_url || '',
      episodeCount: Number(c.episode_count || 0),
      viewCount: raw,
      cappedCount: capped,
      target: 3,
      done: capped >= 3,
    };
  });
  const views = items.reduce((sum, i) => sum + i.cappedCount, 0);
  return {
    level,
    coreCount: core.length,
    targetViews,
    views,
    percent: Math.min(100, Math.round((views / targetViews) * 100)),
    items,
  };
}

export function streakFor(profileId, today = logicalDate()) {
  let cursor = today;
  let streak = 0;
  const todayPlan = db.prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?').get(profileId, today);
  if (!todayPlan || todayPlan.status !== 'completed') cursor = addDays(today, -1);
  for (let i = 0; i < 400; i += 1) {
    const plan = db.prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?').get(profileId, cursor);
    if (!plan || plan.status !== 'completed') break;
    streak += 1;
    cursor = addDays(cursor, -1);
  }
  return streak;
}

export function dailyReport(profile, date = logicalDate()) {
  const plan = db.prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?').get(profile.id, date);
  const serialized = plan ? serializePlan(plan) : null;
  const usage = quotaSnapshot(profile.id, date);
  const sessionTotals = db
    .prepare(
      `SELECT media_type, COALESCE(SUM(effective_sec), 0) AS sec, COUNT(*) AS sessions
       FROM play_sessions WHERE profile_id = ? AND usage_date = ? GROUP BY media_type`,
    )
    .all(profile.id, date);
  const categories = db
    .prepare(
      `SELECT c.category, c.type AS media_type, COALESCE(SUM(s.effective_sec), 0) AS sec
       FROM play_sessions s JOIN episodes e ON e.id = s.episode_id JOIN contents c ON c.id = e.content_id
       WHERE s.profile_id = ? AND s.usage_date = ?
       GROUP BY c.category, c.type ORDER BY sec DESC`,
    )
    .all(profile.id, date);
  return {
    date,
    plan: serialized,
    quota: usage,
    videoSec: usage.video.usedSec,
    audioSec: usage.audio.usedSec,
    videoMin: Math.round((usage.video.usedSec / 60) * 10) / 10,
    audioMin: Math.round((usage.audio.usedSec / 60) * 10) / 10,
    sessions: sessionTotals,
    categories,
    requiredDone: serialized?.requiredDone || 0,
    requiredCount: serialized?.requiredCount || 0,
    completionPct: serialized?.progressPct || 0,
  };
}

export function weeklyReport(profile, endDate = logicalDate()) {
  const dates = lastNDates(endDate, 7);
  const days = dates.map((date) => dailyReport(profile, date));
  const totals = days.reduce(
    (acc, d) => {
      acc.videoSec += d.videoSec;
      acc.audioSec += d.audioSec;
      acc.requiredDone += d.requiredDone;
      acc.requiredCount += d.requiredCount;
      acc.activeDays += d.requiredCount > 0 ? 1 : 0;
      return acc;
    },
    { videoSec: 0, audioSec: 0, requiredDone: 0, requiredCount: 0, activeDays: 0 },
  );
  const categories = new Map();
  for (const d of days) {
    for (const c of d.categories) {
      const key = `${c.media_type}:${c.category}`;
      categories.set(key, (categories.get(key) || 0) + c.sec);
    }
  }
  const goalRow = db
    .prepare("SELECT value FROM settings WHERE family_id = ? AND key = 'weekly_goal_min'")
    .get(profile.family_id);
  const goalMin = Math.max(0, Math.min(10080, Number(goalRow?.value) || 150));
  const goalTotalMin = Math.round(((totals.videoSec + totals.audioSec) / 60) * 10) / 10;
  return {
    startDate: dates[0],
    endDate,
    days: days.map((d) => ({
      date: d.date,
      videoMin: d.videoMin,
      audioMin: d.audioMin,
      requiredDone: d.requiredDone,
      requiredCount: d.requiredCount,
      completionPct: d.completionPct,
    })),
    totals: {
      videoMin: Math.round((totals.videoSec / 60) * 10) / 10,
      audioMin: Math.round((totals.audioSec / 60) * 10) / 10,
      completionPct: totals.requiredCount
        ? Math.round((totals.requiredDone / totals.requiredCount) * 100)
        : 0,
    },
    streak: streakFor(profile.id, endDate),
    goalMin,
    goalTotalMin,
    goalPct: goalMin > 0 ? Math.round((goalTotalMin / goalMin) * 100) : 0,
    categories: [...categories.entries()].map(([key, sec]) => {
      const [mediaType, category] = key.split(':');
      return { mediaType, category, sec, min: Math.round((sec / 60) * 10) / 10 };
    }),
    suggestions: buildSuggestions(totals, days),
  };
}

function buildSuggestions(totals, days) {
  const tips = [];
  const active = days.filter((d) => d.requiredCount > 0);
  const completion = totals.requiredCount ? totals.requiredDone / totals.requiredCount : 0;
  if (active.length === 0) tips.push('今天还没有生成计划，去“今日计划”看看吧。');
  else if (completion < 0.5) tips.push('本周完成率偏低，可以把任务拆小一点，先完成核心视频。');
  else if (completion > 0.85) tips.push('本周完成得很稳定，继续保持固定的看与听时间。');
  if (totals.videoSec > totals.audioSec * 3 && totals.videoSec > 1800) {
    tips.push('视频时间明显多于音频，可以增加睡前或早晨的熏听。');
  }
  if (totals.audioSec < 600) tips.push('本周音频熏听较少，试试每天固定 10 分钟。');
  if (tips.length === 0) tips.push('保持现在的节奏，稳定比一次看很久更重要。');
  return tips;
}

function wordStatsFor(profile) {
  const row = db
    .prepare(
      `SELECT
        SUM(CASE WHEN p.mastered = 1 THEN 1 ELSE 0 END) AS mastered,
        SUM(CASE WHEN p.mastered = 0 AND p.seen_count > 0 THEN 1 ELSE 0 END) AS learning,
        SUM(CASE WHEN p.mastered = 0 AND p.next_review_date <= ? THEN 1 ELSE 0 END) AS due
       FROM word_progress p JOIN words w ON w.id = p.word_id AND w.status = 'active'
       WHERE p.profile_id = ?`,
    )
    .get(logicalDate(), profile.id);
  const total = db
    .prepare("SELECT COUNT(*) AS n FROM words WHERE family_id = ? AND status = 'active' AND level_id <= ?")
    .get(profile.family_id, profile.current_level_id).n;
  return {
    total,
    mastered: row?.mastered || 0,
    learning: row?.learning || 0,
    due: row?.due || 0,
  };
}

function pendingChallengeFor(profile) {
  if (profile.current_level_id >= 24) return null;
  const row = db
    .prepare(
      `SELECT c.*, lf.external_code AS from_code, lt.external_code AS to_code
       FROM level_challenges c
       JOIN levels lf ON lf.id = c.from_level_id
       JOIN levels lt ON lt.id = c.to_level_id
       WHERE c.profile_id = ? AND c.status = 'pending'
       ORDER BY c.created_at DESC LIMIT 1`,
    )
    .get(profile.id);
  if (!row) return null;
  return {
    id: row.id,
    fromLevelId: row.from_level_id,
    toLevelId: row.to_level_id,
    fromLevelCode: row.from_code,
    toLevelCode: row.to_code,
    status: row.status,
    triggerReason: row.trigger_reason,
    createdAt: row.created_at,
  };
}

export function getHome(profile) {
  const plan = getPlan(profile);
  const quota = quotaSnapshot(profile.id);
  const level = getLevel(profile.current_level_id);
  const nextLevel = getLevel(Math.min(24, profile.current_level_id + 1));
  const progress = levelProgress(profile.id, profile.current_level_id);
  const continueRows = db
    .prepare(
      `SELECT h.position_sec, h.updated_at, e.id AS episode_id, e.title AS episode_title,
              e.duration_sec, e.cover_url, c.id AS content_id, c.title AS content_title, c.type,
              c.level_id, c.language, c.status
       FROM history h JOIN episodes e ON e.id = h.episode_id JOIN contents c ON c.id = e.content_id
       WHERE h.profile_id = ? AND c.status = 'active' AND e.status = 'active'
       ORDER BY h.updated_at DESC LIMIT 12`,
    )
    .all(profile.id);
  const continueRow = continueRows.find((row) =>
    contentAllowedForProfile(profile, {
      id: row.content_id,
      level_id: row.level_id,
      language: row.language,
      status: row.status,
    }),
  );
  const todayContentIds = plan.tasks.map((t) => t.contentId).filter(Boolean);
  const recommendationRows = db
    .prepare(
      `SELECT c.*, (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count
       FROM contents c WHERE c.family_id = ? AND c.status = 'active'
       ORDER BY CASE WHEN c.level_id = ? THEN 0 ELSE 1 END, c.featured DESC, c.created_at DESC LIMIT 18`,
    )
    .all(profile.family_id, profile.current_level_id);
  const recommendations = recommendationRows
    .filter((c) => !todayContentIds.includes(c.id) && contentAllowedForProfile(profile, c))
    .slice(0, 10)
    .map((c) => ({
      id: c.id,
      type: c.type,
      title: c.title,
      subtitle: c.subtitle,
      description: c.description,
      coverUrl: c.cover_url,
      levelId: c.level_id,
      levelCode: getLevel(c.level_id)?.external_code,
      contentRole: c.content_role,
      category: c.category,
      episodeCount: c.episode_count,
      favorite: Boolean(
        db.prepare('SELECT 1 FROM favorites WHERE profile_id = ? AND content_id = ?').get(profile.id, c.id),
      ),
    }));
  const favoritesCount = db
    .prepare('SELECT COUNT(*) AS n FROM favorites WHERE profile_id = ?')
    .get(profile.id).n;
  const playlistRows = db
    .prepare(
      `SELECT p.*, (SELECT COUNT(*) FROM playlist_items i WHERE i.playlist_id = p.id) AS item_count,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM playlist_items i
          JOIN episodes e ON e.id = i.episode_id WHERE i.playlist_id = p.id) AS total_duration_sec
       FROM playlists p WHERE p.family_id = ? AND p.locked = 0
       ORDER BY p.updated_at DESC LIMIT 8`,
    )
    .all(profile.family_id);
  const playlistItems = playlistRows.map((p) => ({
    id: p.id,
    name: p.name,
    description: p.description,
    coverUrl: p.cover_url,
    itemCount: p.item_count || 0,
    totalDurationSec: p.total_duration_sec || 0,
  }));
  const homePlaylistId = getProfileSettings(profile.id).home_playlist_id || '';
  const homePlaylist = playlistItems.find((p) => p.id === homePlaylistId) || null;
  return {
    profile: publicProfile(profile),
    level,
    nextLevel,
    plan,
    quota,
    progress,
    streak: streakFor(profile.id),
    wordStats: wordStatsFor(profile),
    pendingChallenge: pendingChallengeFor(profile),
    continue: continueRow
      ? {
          episodeId: continueRow.episode_id,
          episodeTitle: continueRow.episode_title,
          contentId: continueRow.content_id,
          contentTitle: continueRow.content_title,
          mediaType: continueRow.type,
          positionSec: continueRow.position_sec,
          durationSec: continueRow.duration_sec,
          coverUrl: continueRow.cover_url,
          updatedAt: continueRow.updated_at,
        }
      : null,
    recommendations,
    favoritesCount,
    playlists: playlistItems,
    homePlaylist,
  };
}

export function resumeSession(sessionId, profile, minutes = 15) {
  const session = db
    .prepare('SELECT * FROM play_sessions WHERE id = ? AND profile_id = ?')
    .get(sessionId, profile.id);
  if (!session) return null;
  if (session.locked_reason === 'QUIET_HOURS') return { error: 'QUIET_HOURS' };
  const bonus = clamp(minutes, 1, 60) * 60;
  db.prepare(
    `UPDATE play_sessions SET status = 'active', locked_reason = NULL,
      limit_bonus_sec = limit_bonus_sec + ? WHERE id = ?`,
  ).run(bonus, session.id);
  return {
    session: serializeSession(db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(session.id)),
    quota: quotaFor(profile.id, session.media_type),
  };
}

export function monthlyReport(profile, month) {
  const m = /^(\d{4})-(\d{2})$/.exec(month || '');
  let cursor;
  let daysInMonth;
  if (m) {
    const year = Number(m[1]);
    const mon = Number(m[2]);
    daysInMonth = new Date(Date.UTC(year, mon, 0)).getUTCDate();
    cursor = `${m[1]}-${m[2]}-01`;
  } else {
    const today = logicalDate();
    cursor = `${today.slice(0, 7)}-01`;
    daysInMonth = new Date(Date.UTC(Number(today.slice(0, 4)), Number(today.slice(5, 7)), 0)).getUTCDate();
  }
  const dates = Array.from({ length: daysInMonth }, (_, i) => addDays(cursor, i));
  const today = logicalDate();
  const days = dates
    .filter((d) => d <= today)
    .map((date) => {
      const plan = db.prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?').get(profile.id, date);
      const usage = quotaSnapshot(profile.id, date);
      return {
        date,
        videoMin: Math.round((usage.video.usedSec / 60) * 10) / 10,
        audioMin: Math.round((usage.audio.usedSec / 60) * 10) / 10,
        requiredDone: plan ? serializePlan(plan).requiredDone : 0,
        requiredCount: plan ? serializePlan(plan).requiredCount : 0,
        planStatus: plan?.status || 'none',
      };
    });
  const totals = days.reduce(
    (acc, d) => {
      acc.videoSec += Math.round(d.videoMin * 60);
      acc.audioSec += Math.round(d.audioMin * 60);
      acc.requiredDone += d.requiredDone;
      acc.requiredCount += d.requiredCount;
      if (d.requiredCount > 0) acc.activeDays += 1;
      if (d.requiredCount > 0 && d.requiredDone === d.requiredCount) acc.completedDays += 1;
      return acc;
    },
    { videoSec: 0, audioSec: 0, requiredDone: 0, requiredCount: 0, activeDays: 0, completedDays: 0 },
  );
  return {
    month: cursor.slice(0, 7),
    days,
    totals: {
      videoMin: Math.round((totals.videoSec / 60) * 10) / 10,
      audioMin: Math.round((totals.audioSec / 60) * 10) / 10,
      completionPct: totals.requiredCount
        ? Math.round((totals.requiredDone / totals.requiredCount) * 100)
        : 0,
      activeDays: totals.activeDays,
      completedDays: totals.completedDays,
    },
    streak: streakFor(profile.id),
  };
}

export function profileStats(profile) {
  const progress = levelProgress(profile.id, profile.current_level_id);
  const nextLevel = getLevel(Math.min(24, profile.current_level_id + 1));
  const usage = db
    .prepare(
      `SELECT media_type, COALESCE(SUM(used_sec), 0) AS sec FROM quota_usage WHERE profile_id = ? GROUP BY media_type`,
    )
    .all(profile.id);
  const totals = { videoSec: 0, audioSec: 0 };
  for (const row of usage) totals[row.media_type === 'video' ? 'videoSec' : 'audioSec'] = row.sec;
  const contentViews = db
    .prepare('SELECT COALESCE(SUM(view_count), 0) AS n FROM content_progress WHERE profile_id = ?')
    .get(profile.id).n;
  const episodesFinished = db
    .prepare('SELECT COUNT(*) AS n FROM watch_progress WHERE profile_id = ? AND completed = 1')
    .get(profile.id).n;
  const weekly = weeklyReport(profile);
  const badges = [
    { key: 'first_week', name: '启程小芽', desc: '完成第一天的计划', earned: weekly.totals.completionPct > 0 || profile.stars > 0 },
    { key: 'streak3', name: '三日发芽', desc: '连续 3 天完成计划', earned: streakFor(profile.id) >= 3 },
    { key: 'episodes10', name: '故事收集者', desc: '看完或听完 10 集', earned: episodesFinished >= 10 },
    { key: 'audio100', name: '耳朵旅行家', desc: '累计熏听 100 分钟', earned: totals.audioSec >= 6000 },
    { key: 'core9', name: '核心三刷', desc: '把 3 个核心内容各看 3 次', earned: progress.views >= 9 },
  ];
  return {
    profile: publicProfile(profile),
    level: getLevel(profile.current_level_id),
    nextLevel,
    progress,
    streak: streakFor(profile.id),
    stars: db.prepare('SELECT stars FROM profiles WHERE id = ?').get(profile.id).stars,
    totals: {
      videoMin: Math.round((totals.videoSec / 60) * 10) / 10,
      audioMin: Math.round((totals.audioSec / 60) * 10) / 10,
      contentViews,
      episodesFinished,
    },
    badges,
    weekly,
  };
}

export function publicProfile(p) {
  const level = getLevel(p.current_level_id);
  return {
    id: p.id,
    name: p.name,
    avatar: p.avatar,
    color: p.color,
    birthDate: p.birth_date,
    currentLevelId: p.current_level_id,
    level,
    stars: p.stars,
    createdAt: p.created_at,
  };
}
