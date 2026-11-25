/**
 * 阶段 3：扭蛋机 + 装饰系统。
 *
 * 设计原则（家庭版去商业化）：
 *  - 成长币只能靠学习行为获得，不能充值
 *  - 扭蛋消耗成长币，按权重随机
 *  - 抽到重复的装饰返还一半币（避免孩子白花）
 *  - 装饰只做展示，不影响任何功能
 */
import { db } from './db.js';
import { nowIso } from './time.js';

const REFUND_RATIO = 0.5;

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeDecoration(row, extra = {}) {
  if (!row) return null;
  return {
    id: row.id,
    code: row.code,
    name: row.name,
    emoji: row.emoji,
    rarity: row.rarity,
    costCoins: row.cost_coins,
    weight: row.weight,
    owned: Boolean(row.owned),
    equipped: Boolean(row.equipped),
    obtainedAt: row.obtained_at || null,
    ...extra,
  };
}

/** 某家庭的装饰池（含孩子拥有状态与当前装备状态）。 */
export function listDecorations(profileId, familyId) {
  const house = db.prepare('SELECT decoration FROM growth_house WHERE profile_id = ?').get(profileId);
  const equipped = house?.decoration || '';
  const rows = db
    .prepare(
      `SELECT d.*, pd.obtained_at,
        CASE WHEN pd.decoration_id IS NULL THEN 0 ELSE 1 END AS owned
       FROM decorations d
       LEFT JOIN profile_decorations pd ON pd.decoration_id = d.id AND pd.profile_id = ?
       WHERE d.family_id = ?
       ORDER BY d.sort, d.created_at`,
    )
    .all(profileId, familyId);
  return rows.map((r) => serializeDecoration(r, { equipped: r.code === equipped }));
}

/** 扭蛋：消耗币 → 按权重随机 → 写入拥有。 */
export function pullGacha(profileId, familyId) {
  const house = db.prepare('SELECT * FROM growth_house WHERE profile_id = ?').get(profileId);
  if (!house) return { error: 'HOUSE_MISSING' };

  const pool = db
    .prepare('SELECT * FROM decorations WHERE family_id = ? AND weight > 0')
    .all(familyId);
  if (!pool.length) return { error: 'POOL_EMPTY' };

  // 单次扭蛋成本取最便宜的一档（10 币），保证新孩子也能体验
  const cost = Math.min(...pool.map((d) => d.cost_coins || 10));
  if (house.coins < cost) {
    return { error: 'NOT_ENOUGH_COINS', need: cost, have: house.coins };
  }

  // 加权随机
  const totalWeight = pool.reduce((sum, d) => sum + (d.weight || 0), 0);
  let roll = Math.random() * totalWeight;
  let picked = pool[pool.length - 1];
  for (const d of pool) {
    roll -= d.weight || 0;
    if (roll <= 0) {
      picked = d;
      break;
    }
  }

  // 是否已拥有
  const owned = db
    .prepare('SELECT 1 AS x FROM profile_decorations WHERE profile_id = ? AND decoration_id = ?')
    .get(profileId, picked.id);
  const isNew = !owned;
  const refund = isNew ? 0 : Math.floor(cost * REFUND_RATIO);
  const netCost = cost - refund;
  const now = nowIso();

  // 扣币
  db.prepare('UPDATE growth_house SET coins = coins - ?, updated_at = ? WHERE profile_id = ?').run(
    netCost,
    now,
    profileId,
  );

  if (isNew) {
    db.prepare(
      'INSERT INTO profile_decorations (profile_id, decoration_id, obtained_at) VALUES (?, ?, ?)',
    ).run(profileId, picked.id, now);
  }

  db.prepare(
    'INSERT INTO gacha_pulls (id, profile_id, decoration_id, cost_coins, is_new, created_at) VALUES (?, ?, ?, ?, ?, ?)',
  ).run(uid('pull'), profileId, picked.id, netCost, isNew ? 1 : 0, now);

  const after = db.prepare('SELECT coins FROM growth_house WHERE profile_id = ?').get(profileId);
  return {
    decoration: serializeDecoration(picked, { owned: true }),
    isNew,
    cost,
    refund,
    netCost,
    coinsAfter: after?.coins ?? 0,
  };
}

/** 装备某个已拥有的装饰；传空则取消装备。 */
export function equipDecoration(profileId, decorationCode) {
  if (!decorationCode) {
    db.prepare('UPDATE growth_house SET decoration = ?, updated_at = ? WHERE profile_id = ?').run(
      '',
      nowIso(),
      profileId,
    );
    return { equipped: null };
  }
  const row = db
    .prepare(
      `SELECT d.* FROM decorations d
       JOIN profile_decorations pd ON pd.decoration_id = d.id
       WHERE d.code = ? AND pd.profile_id = ?`,
    )
    .get(decorationCode, profileId);
  if (!row) return { error: 'NOT_OWNED' };

  db.prepare('UPDATE growth_house SET decoration = ?, updated_at = ? WHERE profile_id = ?').run(
    row.code,
    nowIso(),
    profileId,
  );
  return { equipped: serializeDecoration(row, { owned: true, equipped: true }) };
}

/** 当前装备的装饰（用于小屋展示）。 */
export function equippedDecoration(profileId) {
  const house = db.prepare('SELECT decoration FROM growth_house WHERE profile_id = ?').get(profileId);
  const code = house?.decoration || '';
  if (!code) return null;
  const row = db.prepare('SELECT * FROM decorations WHERE code = ?').get(code);
  return row ? serializeDecoration(row, { owned: true, equipped: true }) : null;
}

/** 最近抽取记录（给家长看孩子抽了什么）。 */
export function recentPulls(profileId, limit = 10) {
  const rows = db
    .prepare(
      `SELECT g.*, d.name, d.emoji, d.rarity
       FROM gacha_pulls g JOIN decorations d ON d.id = g.decoration_id
       WHERE g.profile_id = ?
       ORDER BY g.created_at DESC LIMIT ?`,
    )
    .all(profileId, Math.min(Math.max(limit, 1), 50));
  return rows.map((r) => ({
    id: r.id,
    name: r.name,
    emoji: r.emoji,
    rarity: r.rarity,
    isNew: Boolean(r.is_new),
    costCoins: r.cost_coins,
    createdAt: r.created_at,
  }));
}

/** 管理端：新增装饰。 */
export function createDecoration(familyId, body) {
  const now = nowIso();
  const id = uid('deco');
  const code = String(body.code || '').trim() || id;
  const maxSort = db
    .prepare('SELECT COALESCE(MAX(sort), 0) AS n FROM decorations WHERE family_id = ?')
    .get(familyId).n;
  db.prepare(
    `INSERT INTO decorations (id, family_id, code, name, emoji, rarity, cost_coins, weight, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    familyId,
    code,
    String(body.name || '').trim(),
    String(body.emoji || '🎁').trim(),
    ['common', 'rare', 'epic'].includes(body.rarity) ? body.rarity : 'common',
    Number(body.costCoins) || 10,
    Number(body.weight) || 100,
    Number(body.sort) || maxSort + 10,
    now,
  );
  return db.prepare('SELECT * FROM decorations WHERE id = ?').get(id);
}
