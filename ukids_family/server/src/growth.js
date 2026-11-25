/**
 * 阶段 3：成长小屋（树等级 / 成长币 / 徽章）。
 *
 * 设计原则（家庭版去商业化）：
 *  - 只做正向激励，不做消耗/抽奖/付费
 *  - 成长币只能通过完成任务、看内容、跟读获得
 *  - 树等级由累计经验决定，经验来自真实学习行为
 *
 * 经验规则（每项每日去重，避免刷）：
 *  - 完成一个每日任务：+10 exp
 *  - 跟读录音提交一次：+5 exp
 *  - 完成一个课包步骤：+15 exp
 *
 * 树等级：每 100 exp 升 1 级，最多 20 级。
 */
import { db } from './db.js';
import { logicalDate, nowIso } from './time.js';

const EXP_PER_LEVEL = 100;
const MAX_TREE_LEVEL = 20;

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function ensureHouse(profileId) {
  const row = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  if (row) return row;
  const now = nowIso();
  db.prepare(
    'INSERT INTO growth_house (profile_id, tree_level, tree_exp, coins, decoration, updated_at) VALUES (?, 1, 0, 0, ?, ?)',
  ).run(profileId, '', now);
  return db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
}

export function serializeHouse(row, extra = {}) {
  if (!row) return null;
  const expInLevel = row.tree_exp % EXP_PER_LEVEL;
  return {
    treeLevel: row.tree_level,
    treeExp: row.tree_exp,
    expInLevel,
    expToNext: EXP_PER_LEVEL - expInLevel,
    coins: row.coins,
    decoration: row.decoration || '',
    maxLevel: MAX_TREE_LEVEL,
    progressPct: Math.round((expInLevel / EXP_PER_LEVEL) * 100),
    ...extra,
  };
}

/**
 * 加经验。refId 用于每日去重。
 */
export function addExp(profileId, amount, reason, refId) {
  if (amount <= 0) return { gained: 0, levelUp: false, house: serializeHouse(ensureHouse(profileId)) };

  const dedupeKey = `${logicalDate()}::${refId}`;
  const existing = db
    .prepare('SELECT id FROM coin_ledger WHERE profile_id = ? AND reason = ? AND ref_id = ?')
    .get(profileId, `exp_${reason}`, dedupeKey);
  if (existing) {
    return { gained: 0, levelUp: false, house: serializeHouse(ensureHouse(profileId)) };
  }

  const house = ensureHouse(profileId);
  const beforeLevel = house.tree_level;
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
  ).run(uid('exp'), profileId, `exp_${reason}`, dedupeKey, amount, nowIso());

  return {
    gained: amount,
    levelUp: newLevel > beforeLevel,
    house: serializeHouse(db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId)),
  };
}

/** 加成长币（与经验分开记账）。 */
export function addCoins(profileId, amount, reason, refId) {
  if (amount <= 0) return serializeHouse(ensureHouse(profileId));
  const dedupe = `${logicalDate()}::${refId}`;
  const exists = db
    .prepare('SELECT id FROM coin_ledger WHERE profile_id = ? AND reason = ? AND ref_id = ?')
    .get(profileId, `coin_${reason}`, dedupe);
  if (exists) return serializeHouse(ensureHouse(profileId));

  ensureHouse(profileId);
  db.prepare('UPDATE growth_house SET coins = coins + ?, updated_at = ? WHERE profile_id = ?').run(
    amount,
    nowIso(),
    profileId,
  );
  db.prepare(
    'INSERT INTO coin_ledger (id, profile_id, reason, ref_id, amount, created_at) VALUES (?, ?, ?, ?, ?, ?)',
  ).run(uid('coin'), profileId, `coin_${reason}`, dedupe, amount, nowIso());
  return serializeHouse(ensureHouse(profileId));
}

/* ---- 单词游戏（P0）---- */

/**
 * 单词游戏结算。
 *
 * 原版的游戏化闭环是「学 → 玩 → 币 → 扭蛋」，我们之前断在「玩」。
 * 这里把「玩」接回来：一局 8 题，按正确率发币。
 *
 * 防刷设计：
 *   - addCoins 内部按「日期 + refId」去重，同一天同一档只发一次。
 *   - 因此一天内反复刷同一档拿不到重复奖励；想过更高档必须真的答对更多。
 */
export function grantGameCoins(profileId, correct, total) {
  const c = Math.max(0, Number(correct) || 0);
  const t = Math.max(1, Number(total) || 8);
  const pct = c / t;

  let amount = 0;
  let tier = 'none';
  if (pct >= 1) {
    amount = 5;
    tier = 'perfect';
  } else if (pct >= 0.7) {
    amount = 3;
    tier = 'pass';
  }

  const house = amount > 0 ? addCoins(profileId, amount, `word_game_${tier}`, `word_game_${tier}`) : serializeHouse(ensureHouse(profileId));

  return {
    correct: c,
    total: t,
    percent: Math.round(pct * 100),
    tier,
    coinsGained: amount,
    coins: house?.coins || 0,
  };
}

/* ---- 徽章 ---- */

export function serializeBadge(row, extra = {}) {
  if (!row) return null;
  return {
    id: row.id,
    code: row.code,
    title: row.title,
    description: row.description,
    icon: row.icon,
    ruleType: row.rule_type,
    ruleValue: row.rule_value,
    earned: Boolean(row.earned),
    earnedAt: row.earned_at || null,
    ...extra,
  };
}

export function listBadges(profileId, familyId) {
  const rows = db
    .prepare(
      `SELECT b.*, pb.earned_at,
        CASE WHEN pb.badge_id IS NULL THEN 0 ELSE 1 END AS earned
       FROM badges b
       LEFT JOIN profile_badges pb ON pb.badge_id = b.id AND pb.profile_id = ?
       WHERE b.family_id = ?
       ORDER BY b.sort, b.created_at`,
    )
    .all(profileId, familyId);
  return rows.map(serializeBadge);
}

export function createBadge(familyId, body) {
  const id = uid('badge');
  const maxSort = db.prepare('SELECT COALESCE(MAX(sort), 0) AS n FROM badges WHERE family_id = ?').get(familyId).n;
  db.prepare(
    `INSERT INTO badges (id, family_id, code, title, description, icon, rule_type, rule_value, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    familyId,
    String(body.code || id).trim(),
    String(body.title || '').trim(),
    String(body.description || '').trim(),
    String(body.icon || '🏅').trim(),
    String(body.ruleType || 'manual'),
    Number(body.ruleValue) || 0,
    Number(body.sort) || maxSort + 10,
    nowIso(),
  );
  return db.prepare('SELECT * FROM badges WHERE id = ?').get(id);
}

export function awardBadge(profileId, badgeCode, familyId) {
  const badge = db
    .prepare('SELECT * FROM badges WHERE family_id = ? AND code = ?')
    .get(familyId, badgeCode);
  if (!badge) return null;
  const exists = db
    .prepare('SELECT 1 AS x FROM profile_badges WHERE profile_id = ? AND badge_id = ?')
    .get(profileId, badge.id);
  if (exists) return { awarded: false, badge: serializeBadge(badge, { earned: true }) };

  const now = nowIso();
  db.prepare('INSERT INTO profile_badges (profile_id, badge_id, earned_at) VALUES (?, ?, ?)').run(
    profileId,
    badge.id,
    now,
  );
  return { awarded: true, badge: serializeBadge(badge, { earned: true, earnedAt: now }) };
}

/**
 * 根据统计数据自动检查应得徽章。
 */
export function checkAutoBadges(profile, stats) {
  const familyId = profile.family_id;
  const earned = [];

  const rules = [
    { code: 'first_task', when: () => (stats.totalTasksDone || 0) >= 1 },
    { code: 'ten_tasks', when: () => (stats.totalTasksDone || 0) >= 10 },
    { code: 'streak_3', when: () => (stats.streak || 0) >= 3 },
    { code: 'streak_7', when: () => (stats.streak || 0) >= 7 },
    { code: 'words_10', when: () => (stats.masteredWords || 0) >= 10 },
    { code: 'words_50', when: () => (stats.masteredWords || 0) >= 50 },
    { code: 'speak_20', when: () => (stats.recordings || 0) >= 20 },
  ];

  for (const r of rules) {
    if (!r.when()) continue;
    const result = awardBadge(profile.id, r.code, familyId);
    if (result?.awarded) {
      earned.push(result.badge);
      // 阶段 3（修复）：徽章解锁给成长币，让「收集成就」和「扭蛋机」连起来。
      // refId 用徽章 code，保证同一个徽章只给一次。
      try {
        addCoins(profile.id, 5, 'badge', r.code);
      } catch {
        /* 币失败不影响徽章发放 */
      }
    }
  }
  return earned;
}

/** 成长小屋总览：房子 + 徽章 + 最近流水。 */
export function houseOverview(profile) {
  const house = ensureHouse(profile.id);
  const badges = listBadges(profile.id, profile.family_id);
  const earnedCount = badges.filter((b) => b.earned).length;

  const recent = db
    .prepare(
      `SELECT reason, amount, created_at FROM coin_ledger
       WHERE profile_id = ? AND reason LIKE 'exp_%'
       ORDER BY created_at DESC LIMIT 10`,
    )
    .all(profile.id);

  return serializeHouse(house, {
    badges,
    earnedBadges: earnedCount,
    totalBadges: badges.length,
    recentExp: recent.map((r) => ({
      reason: r.reason.replace(/^exp_/, ''),
      amount: r.amount,
      createdAt: r.created_at,
    })),
  });
}

/** 默认徽章集（首次建库时写入）。 */
export const DEFAULT_BADGES = [
  { code: 'first_task', title: '第一步', description: '完成第一个每日任务', icon: '🌱', ruleType: 'auto', ruleValue: 1, sort: 10 },
  { code: 'ten_tasks', title: '坚持十天', description: '累计完成 10 个任务', icon: '🌿', ruleType: 'auto', ruleValue: 10, sort: 20 },
  { code: 'streak_3', title: '连续三天', description: '连续 3 天完成每日计划', icon: '🔥', ruleType: 'auto', ruleValue: 3, sort: 30 },
  { code: 'streak_7', title: '一周不落', description: '连续 7 天完成每日计划', icon: '⭐', ruleType: 'auto', ruleValue: 7, sort: 40 },
  { code: 'words_10', title: '十词小达人', description: '掌握 10 个单词', icon: '📚', ruleType: 'auto', ruleValue: 10, sort: 50 },
  { code: 'words_50', title: '词汇探索家', description: '掌握 50 个单词', icon: '🎓', ruleType: 'auto', ruleValue: 50, sort: 60 },
  { code: 'speak_20', title: '开口小勇士', description: '完成 20 次跟读', icon: '🎤', ruleType: 'auto', ruleValue: 20, sort: 70 },
  { code: 'level_up', title: '升级啦', description: '成功晋升一个级别', icon: '🚀', ruleType: 'auto', ruleValue: 1, sort: 80 },
];
