/**
 * 阶段 1：晋级挑战。
 *
 * 规则（对齐原版「目标达成触发进阶挑战，家长确认」）：
 *  - 当前级别进度达到阈值（默认 100%）且该级别无待处理挑战时，自动创建 pending 挑战。
 *  - 家长确认(accept) → 孩子升到下一级，挑战记为 accepted。
 *  - 家长拒绝(decline) → 挑战记为 declined，不再对同一级别重复触发（UNIQUE 约束）。
 *  - 最高级 P24 不产生挑战。
 */
import { db } from './db.js';
import { nowIso } from './time.js';
import { levelProgress } from './learning.js';

const THRESHOLD = 100;

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeChallenge(row) {
  if (!row) return null;
  return {
    id: row.id,
    fromLevelId: row.from_level_id,
    toLevelId: row.to_level_id,
    fromLevelCode: row.from_code || null,
    toLevelCode: row.to_code || null,
    status: row.status,
    triggerReason: row.trigger_reason,
    createdAt: row.created_at,
    decidedAt: row.decided_at,
  };
}

/** 检查并创建待处理挑战；返回当前 pending 挑战（若有）。 */
export function checkLevelChallenge(profile) {
  const existing = db
    .prepare(
      `SELECT c.*, lf.external_code AS from_code, lt.external_code AS to_code
       FROM level_challenges c
       JOIN levels lf ON lf.id = c.from_level_id
       JOIN levels lt ON lt.id = c.to_level_id
       WHERE c.profile_id = ? AND c.status = 'pending'
       ORDER BY c.created_at DESC LIMIT 1`,
    )
    .get(profile.id);
  if (existing) return serializeChallenge(existing);

  const levelId = profile.current_level_id;
  if (levelId >= 24) return null;

  const progress = levelProgress(profile.id, levelId);
  if (!progress || progress.percent < THRESHOLD) return null;

  // 同一级别只触发一次（UNIQUE 约束会拦住已 declined 的情况）
  const tried = db
    .prepare('SELECT 1 AS x FROM level_challenges WHERE profile_id = ? AND from_level_id = ?')
    .get(profile.id, levelId);
  if (tried) return null;

  const id = uid('chal');
  try {
    db.prepare(
      `INSERT INTO level_challenges (id, profile_id, from_level_id, to_level_id, status, trigger_reason, created_at)
       VALUES (?, ?, ?, ?, 'pending', ?, ?)`,
    ).run(
      id,
      profile.id,
      levelId,
      levelId + 1,
      `核心内容已看满 3 遍，当前级别进度 ${progress.percent}%`,
      nowIso(),
    );
  } catch {
    return null;
  }

  const row = db
    .prepare(
      `SELECT c.*, lf.external_code AS from_code, lt.external_code AS to_code
       FROM level_challenges c
       JOIN levels lf ON lf.id = c.from_level_id
       JOIN levels lt ON lt.id = c.to_level_id
       WHERE c.id = ?`,
    )
    .get(id);
  return serializeChallenge(row);
}

export function listChallenges(profileId) {
  const rows = db
    .prepare(
      `SELECT c.*, lf.external_code AS from_code, lt.external_code AS to_code
       FROM level_challenges c
       JOIN levels lf ON lf.id = c.from_level_id
       JOIN levels lt ON lt.id = c.to_level_id
       WHERE c.profile_id = ?
       ORDER BY c.created_at DESC LIMIT 20`,
    )
    .all(profileId);
  return rows.map(serializeChallenge);
}

/**
 * 处理挑战。
 * @returns {{ok:boolean, reason?:string, challenge?:object, profile?:object}}
 */
export function decideChallenge(profile, challengeId, accept) {
  const row = db
    .prepare('SELECT * FROM level_challenges WHERE id = ? AND profile_id = ?')
    .get(challengeId, profile.id);
  if (!row) return { ok: false, reason: '没有找到这个挑战' };
  if (row.status !== 'pending') return { ok: false, reason: '这个挑战已经处理过了' };

  const now = nowIso();
  if (!accept) {
    db.prepare("UPDATE level_challenges SET status = 'declined', decided_at = ? WHERE id = ?").run(
      now,
      challengeId,
    );
    return {
      ok: true,
      challenge: serializeChallenge({ ...row, status: 'declined', decided_at: now }),
    };
  }

  // 接受：升到下一级（同时确保不超过 24）
  const nextLevel = Math.min(row.to_level_id, 24);
  db.prepare("UPDATE level_challenges SET status = 'accepted', decided_at = ? WHERE id = ?").run(
    now,
    challengeId,
  );
  db.prepare('UPDATE profiles SET current_level_id = ?, updated_at = ? WHERE id = ?').run(
    nextLevel,
    now,
    profile.id,
  );

  const updated = db.prepare('SELECT * FROM profiles WHERE id = ?').get(profile.id);
  return {
    ok: true,
    challenge: serializeChallenge({ ...row, status: 'accepted', decided_at: now }),
    profile: updated,
  };
}
