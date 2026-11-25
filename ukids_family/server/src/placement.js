/**
 * 阶段 E1：入门测级。
 *
 * 目的：新用户不知道孩子该从哪一级开始。让家长（或孩子一起）
 * 做一组从易到难的小题，按答对数给出建议起始级别。
 *
 * 设计取舍：
 *   - 不生成为每个家庭单独的题库，直接用词库里已有的单词出题。
 *     选项从同级别其它词里取样，一个词一个正确答案 + 3 个干扰项。
 *   - 24 个级别分 6 档（每档 4 级），每档抽 2 题，共 12 题。
 *     做成「阶梯」而不是固定乱序：答错当前档就停，避免孩子在完全
 *     听不懂的级别上被连续打击。
 *   - 评分只看正确数，不做时间/音频判定（家庭版没有 ASR）。
 *   - 测级结果只写一个建议级别，不改孩子当前级别；
 *     家长确认后由现有 PATCH /profiles/:id 改，避免误操作。
 */
import crypto from 'node:crypto';

import { db } from './db.js';

/** 档位到级别区间（24 级分 6 档）。 */
const BANDS = [
  { code: 'A', from: 1, to: 4, label: '启蒙起步' },
  { code: 'B', from: 5, to: 8, label: '日常短句' },
  { code: 'C', from: 9, to: 12, label: '连续对话' },
  { code: 'D', from: 13, to: 16, label: '故事理解' },
  { code: 'E', from: 17, to: 20, label: '长句表达' },
  { code: 'F', from: 21, to: 24, label: '自由听说' },
];

const QUESTIONS_PER_BAND = 2;

function uid(prefix) {
  return `${prefix}_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
}

function shuffle(list) {
  const copy = [...list];
  for (let i = copy.length - 1; i > 0; i -= 1) {
    const j = crypto.randomInt(i + 1);
    [copy[i], copy[j]] = [copy[j], copy[i]];
  }
  return copy;
}

/**
 * 确定性洗牌：同一个 seed 总是得到同一个顺序。
 *
 * 为什么必须确定：评分时要把用户提交的 wordId 与题目对应起来，
 * 如果每次 buildQuestions 都重新随机抽题，正确答案就对不上了。
 * 用 seed 保证「取题」和「评分」看到的是同一套题；
 * seed 由 familyId + 日期组成，所以同一个家庭当天测的题是固定的，
 * 隔天会换一批（避免反复测记忆答案）。
 */
function seededShuffle(list, seed) {
  const copy = [...list];
  let state = 0;
  for (let i = 0; i < seed.length; i += 1) {
    state = (state * 31 + seed.charCodeAt(i)) >>> 0;
  }
  const next = () => {
    // xorshift32
    state ^= state << 13;
    state >>>= 0;
    state ^= state >> 17;
    state ^= state << 5;
    state >>>= 0;
    return state;
  };
  for (let i = copy.length - 1; i > 0; i -= 1) {
    const j = next() % (i + 1);
    [copy[i], copy[j]] = [copy[j], copy[i]];
  }
  return copy;
}

/** 当天的题集 seed。传 date 可复现历史某天的题。 */
function seedFor(familyId, date) {
  return `${familyId}:${date}`;
}

/** 某档里可用的单词（有释义，否则没法做选择题）。 */
function wordsInBand(familyId, band) {
  return db
    .prepare(
      `SELECT id, text, meaning, phonetic, level_id
       FROM words
       WHERE family_id = ? AND status = 'active'
         AND level_id BETWEEN ? AND ?
         AND meaning IS NOT NULL AND meaning != ''
       ORDER BY level_id, created_at`,
    )
    .all(familyId, band.from, band.to);
}

/**
 * 生成测级题目。
 * 单词不够时该档跳过，不会返回残缺题目（缺干扰项的题没法做）。
 *
 * 题集是确定的（seed = familyId + date），保证「取题」与「评分」看到同一套题。
 */
export function buildQuestions(familyId, date = new Date().toISOString().slice(0, 10)) {
  const seed = seedFor(familyId, date);
  const bands = [];
  for (const band of BANDS) {
    const pool = wordsInBand(familyId, band);
    if (pool.length < 4) continue; // 至少 1 正确 + 3 干扰

    const picked = seededShuffle(pool, `${seed}:${band.code}`).slice(0, QUESTIONS_PER_BAND);
    const questions = picked.map((word) => {
      const distractors = seededShuffle(
        pool.filter((w) => w.id !== word.id),
        `${seed}:${band.code}:${word.id}`,
      )
        .slice(0, 3)
        .map((w) => w.meaning);
      const options = seededShuffle([word.meaning, ...distractors], `${seed}:opt:${word.id}`);
      return {
        wordId: word.id,
        text: word.text,
        phonetic: word.phonetic || '',
        levelId: word.level_id,
        options,
        // 只在服务端保留正确答案，客户端拿不到
        answer: word.meaning,
      };
    });

    bands.push({
      code: band.code,
      from: band.from,
      to: band.to,
      label: band.label,
      questions,
    });
  }
  return bands;
}

/** 下发给客户端的版本：去掉 answer。 */
export function publicQuestions(bands) {
  return bands.map((b) => ({
    code: b.code,
    from: b.from,
    to: b.to,
    label: b.label,
    questions: b.questions.map((q) => ({
      wordId: q.wordId,
      text: q.text,
      phonetic: q.phonetic,
      levelId: q.levelId,
      options: q.options,
    })),
  }));
}

/**
 * 评分并给出建议级别。
 *
 * 简单阶梯规则：
 *   - 从最低档往上，连续答对 2 题的档位算「已掌握」，继续往上
 *   - 某档答对 1 题 → 建议该档的起始级别
 *   - 某档答对 0 题 → 建议上一档的起始级别（答错不算会，但也不至于回到 1 级）
 *   - 全对 → 建议最后一档的起始级别
 */
export function scoreAnswers(familyId, answers) {
  // 用与取题相同的 seed（familyId + 今天），保证题库一致
  const bands = buildQuestions(familyId);
  if (!bands.length) return { error: 'NO_QUESTIONS' };

  const answerMap = new Map();
  for (const a of answers || []) {
    if (a && a.wordId) answerMap.set(String(a.wordId), String(a.answer ?? ''));
  }

  let suggestedLevelId = bands[0].from;
  let lastMasteredBand = null;
  const details = [];

  for (const band of bands) {
    let correct = 0;
    for (const q of band.questions) {
      if (answerMap.get(q.wordId) === q.answer) correct += 1;
    }
    const total = band.questions.length;
    details.push({
      code: band.code,
      label: band.label,
      from: band.from,
      to: band.to,
      correct,
      total,
      mastery: total === 0 ? 0 : Math.round((correct / total) * 100),
    });

    if (correct === total) {
      lastMasteredBand = band;
      suggestedLevelId = Math.min(24, band.to + 1);
      continue;
    }

    if (correct > 0) {
      // 部分答对：停在这一档的起点
      suggestedLevelId = band.from;
    } else {
      // 全错：
      //   - 如果上一档已经全对，说明刚好卡在这一档 —— 停在本档起点（进入新档）
      //   - 如果连上一档都没掌握，退回上一档起点（或首档）
      suggestedLevelId = lastMasteredBand ? band.from : bands[0].from;
    }
    break;
  }

  // 全对到顶
  if (lastMasteredBand && lastMasteredBand === bands[bands.length - 1]) {
    suggestedLevelId = bands[bands.length - 1].from;
  }

  const totalCorrect = details.reduce((s, d) => s + d.correct, 0);
  const totalQuestions = details.reduce((s, d) => s + d.total, 0);

  return {
    suggestedLevelId: Math.max(1, Math.min(24, suggestedLevelId)),
    correct: totalCorrect,
    total: totalQuestions,
    percent: totalQuestions === 0 ? 0 : Math.round((totalCorrect / totalQuestions) * 100),
    bands: details,
  };
}

/** 保存一次测级记录（便于家长回看，也避免重复测）。 */
export function saveResult(profileId, familyId, result) {
  const id = uid('plc');
  db.prepare(
    `INSERT INTO placement_results (id, family_id, profile_id, suggested_level_id, correct, total, percent, detail, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    familyId,
    profileId,
    result.suggestedLevelId,
    result.correct,
    result.total,
    result.percent,
    JSON.stringify(result.bands || []),
    new Date().toISOString(),
  );
  return id;
}

export function listResults(profileId, limit = 10) {
  const rows = db
    .prepare(
      `SELECT * FROM placement_results WHERE profile_id = ? ORDER BY created_at DESC LIMIT ?`,
    )
    .all(profileId, Math.min(Math.max(limit, 1), 50));
  return rows.map((r) => ({
    id: r.id,
    suggestedLevelId: r.suggested_level_id,
    correct: r.correct,
    total: r.total,
    percent: r.percent,
    bands: (() => {
      try {
        return JSON.parse(r.detail || '[]');
      } catch {
        return [];
      }
    })(),
    createdAt: r.created_at,
  }));
}
