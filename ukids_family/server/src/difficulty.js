/**
 * 阶段 2.3：U 值难度与剑桥等级对标。
 *
 * U 值是个 0–10 的综合难度分，用来解释「为什么给孩子推这个」：
 * 级别、时长、语种、核心/拓展、年龄跨度综合起来。
 *
 * 算法（不追求与原版一致，追求可解释）：
 *   level      0–4   级别带来的基础难度（P1→0，P24→4）
 *   duration   0–2   单集时长越长越难
 *   language   0–2   纯英文比双语难
 *   role       0–1   核心比拓展简单
 *   ageSpan    0–1   年龄跨度越大越难
 *
 * 结果保留 1 位小数，范围 0–10，并给出 breakdown 供前端展开。
 */

/** 级别 id（1–24）→ 0–4 的基础难度。 */
export function levelDifficulty(levelId) {
  const n = Number(levelId) || 1;
  if (n <= 6) return 0;
  if (n <= 12) return 1.4;
  if (n <= 18) return 2.8;
  return 4;
}

/** 时长难度：<=3 分钟 0，每多 5 分钟 +0.5，封顶 2。 */
export function durationDifficulty(durationSec) {
  const sec = Number(durationSec) || 0;
  if (sec <= 180) return 0;
  return Math.min(2, ((sec - 180) / 300) * 0.5);
}

/** 计算一条内容的 U 值。 */
export function computeUValue(c) {
  const level = levelDifficulty(c.levelId);
  const duration = durationDifficulty(c.durationSec);
  const language = String(c.language || '').toLowerCase().includes('en') ? 2 : 0;
  const role = c.contentRole === 'expand' ? 1 : 0;
  const ageMin = Number(c.ageMin) || 0;
  const ageMax = Number(c.ageMax) || 0;
  const ageSpan = ageMax > ageMin ? Math.min(1, (ageMax - ageMin) / 12) : 0;

  const raw = level + duration + language + role + ageSpan;
  const uValue = Math.round(Math.min(10, raw) * 10) / 10;

  return {
    uValue,
    breakdown: {
      level: Math.round(level * 10) / 10,
      duration: Math.round(duration * 10) / 10,
      language,
      role,
      ageSpan: Math.round(ageSpan * 10) / 10,
    },
  };
}

/**
 * 级别 → 剑桥少儿英语对标。
 *
 * P1–P24 是自研分级，家长更熟悉剑桥体系，
 * 给一个「大致相当于」的映射便于决策。
 * 注意：只是参考，不是官方认证对齐。
 */
export const CAMBRIDGE_MAP = [
  { from: 1, to: 6, code: 'Pre-A1', label: '相当于剑桥 Pre-A1 预备' },
  { from: 7, to: 12, code: 'A1', label: '相当于剑桥 A1 Movers' },
  { from: 13, to: 18, code: 'A2', label: '相当于剑桥 A2 Flyers' },
  { from: 19, to: 24, code: 'A2+', label: 'A2 以上，衔接 KET' },
];

export function cambridgeFor(levelId) {
  const n = Number(levelId) || 1;
  return CAMBRIDGE_MAP.find((m) => n >= m.from && n <= m.to) || CAMBRIDGE_MAP[0];
}

export function cambridgeLabel(levelId) {
  return cambridgeFor(levelId).label;
}
