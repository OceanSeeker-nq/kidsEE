/**
 * 阶段 1：单词卡 / 词句库 / 间隔重复复习。
 *
 * 设计要点：
 *  - 单词可以挂在内容/剧集的时间点上（at_sec），用于"看动画时复现单词"。
 *  - 复习采用简化的间隔重复：stage 0→1→2→3→4→5，间隔 1/2/4/7/15/30 天。
 *  - 掌握(mastered) 判定：review_stage >= 5 且 correct_count >= 5。
 *  - 每日「词汇练习」任务从到期复习队列 + 本级别新词里取。
 */
import { db } from './db.js';
import { logicalDate, nowIso, localDayUtcRange } from './time.js';

const REVIEW_INTERVALS = [1, 2, 4, 7, 15, 30];
const MASTER_STAGE = 5;
const MASTER_CORRECT = 5;

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeWord(row, extra = {}) {
  if (!row) return null;
  return {
    id: row.id,
    kind: row.kind,
    text: row.text,
    phonetic: row.phonetic,
    meaning: row.meaning,
    example: row.example,
    exampleMeaning: row.example_meaning,
    imageUrl: row.image_url,
    audioUrl: row.audio_url,
    levelId: row.level_id,
    contentId: row.content_id,
    episodeId: row.episode_id,
    atSec: row.at_sec,
    category: row.category,
    status: row.status,
    ...extra,
  };
}

/** 列表查询：按级别/内容/分类/收藏筛选。 */
export function listWords(familyId, profileId, opts = {}) {
  const where = ['w.family_id = ?', "w.status = 'active'"];
  // 注意：params 只收 WHERE 子句的参数；JOIN 上的两个 profile_id 在调用 .all() 时单独传入。
  const params = [familyId];

  if (opts.levelId) {
    // 阶段 6：用多对多表判断归属。一个词可能在多个阶段都要学。
    // word_levels 已包含「首次出现的阶段」，所以不需要再 OR w.level_id，
    // 否则两条件取并集会重复计数。
    // 对还没有 word_levels 记录的词（手动新增），回退到 level_id 比较。
    const lv = Number(opts.levelId);
    where.push(
      '(EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)' +
        ' OR (w.level_id = ? AND NOT EXISTS (SELECT 1 FROM word_levels w2 WHERE w2.word_id = w.id)))',
    );
    params.push(lv, lv);
  }
  if (opts.levelMax) {
    where.push('w.level_id <= ?');
    params.push(Number(opts.levelMax));
  }
  if (opts.contentId) {
    where.push('w.content_id = ?');
    params.push(String(opts.contentId));
  }
  if (opts.kind) {
    where.push('w.kind = ?');
    params.push(String(opts.kind));
  }
  if (opts.category) {
    where.push('w.category = ?');
    params.push(String(opts.category));
  }
  const q = String(opts.q || '').trim();
  if (q) {
    where.push('(w.text LIKE ? OR w.meaning LIKE ?)');
    params.push(`%${q}%`, `%${q}%`);
  }
  if (opts.favorite) {
    where.push('f.word_id IS NOT NULL');
  }
  if (opts.dueOnly) {
    where.push('(p.next_review_date IS NOT NULL AND p.next_review_date <= ?)');
    params.push(logicalDate());
  }

  const limit = Math.min(Math.max(Number(opts.limit) || 40, 1), 200);
  const offset = Math.max(Number(opts.offset) || 0, 0);

  const sql = `SELECT w.*,
      COALESCE(p.seen_count, 0) AS seen_count,
      COALESCE(p.correct_count, 0) AS correct_count,
      COALESCE(p.review_stage, 0) AS review_stage,
      p.next_review_date,
      COALESCE(p.mastered, 0) AS mastered,
      CASE WHEN f.word_id IS NULL THEN 0 ELSE 1 END AS favorite
    FROM words w
    LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
    LEFT JOIN word_favorites f ON f.word_id = w.id AND f.profile_id = ?
    WHERE ${where.join(' AND ')}
    ORDER BY w.level_id, w.text
    LIMIT ? OFFSET ?`;

  const rows = db
    .prepare(sql)
    .all(profileId, profileId, ...params, limit + 1, offset);
  const hasMore = rows.length > limit;
  const items = rows.slice(0, limit).map((row) =>
    serializeWord(row, {
      seenCount: row.seen_count,
      correctCount: row.correct_count,
      reviewStage: row.review_stage,
      nextReviewDate: row.next_review_date,
      mastered: Boolean(row.mastered),
      favorite: Boolean(row.favorite),
    }),
  );

  const total = db
    .prepare(
      `SELECT COUNT(*) AS n FROM words w
       LEFT JOIN word_favorites f ON f.word_id = w.id AND f.profile_id = ?
       WHERE ${where.join(' AND ')}`,
    )
    .get(profileId, ...params).n;

  return { items, total, hasMore, limit, offset };
}

export function getWord(wordId, familyId, profileId) {
  const row = db
    .prepare(
      `SELECT w.*,
        COALESCE(p.seen_count, 0) AS seen_count,
        COALESCE(p.correct_count, 0) AS correct_count,
        COALESCE(p.review_stage, 0) AS review_stage,
        p.next_review_date,
        COALESCE(p.mastered, 0) AS mastered,
        CASE WHEN f.word_id IS NULL THEN 0 ELSE 1 END AS favorite
       FROM words w
       LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
       LEFT JOIN word_favorites f ON f.word_id = w.id AND f.profile_id = ?
       WHERE w.id = ? AND w.family_id = ? AND w.status = 'active'`,
    )
    .get(profileId, profileId, wordId, familyId);
  if (!row) return null;
  return serializeWord(row, {
    seenCount: row.seen_count,
    correctCount: row.correct_count,
    reviewStage: row.review_stage,
    nextReviewDate: row.next_review_date,
    mastered: Boolean(row.mastered),
    favorite: Boolean(row.favorite),
  });
}

/** 记录一次答题结果，推进间隔重复。 */
export function reviewWord(profileId, wordId, correct) {
  const now = nowIso();
  const today = logicalDate();
  const existing = db
    .prepare('SELECT * FROM word_progress WHERE profile_id = ? AND word_id = ?')
    .get(profileId, wordId);

  if (!existing) {
    const stage = correct ? 1 : 0;
    db.prepare(
      `INSERT INTO word_progress
        (profile_id, word_id, seen_count, correct_count, review_stage, next_review_date, mastered, first_seen_at, last_seen_at)
       VALUES (?, ?, 1, ?, ?, ?, 0, ?, ?)`,
    ).run(profileId, wordId, correct ? 1 : 0, stage, dateAfter(stage, today), now, now);
    return getProgress(profileId, wordId);
  }

  const seen = existing.seen_count + 1;
  const correctCount = existing.correct_count + (correct ? 1 : 0);
  // 答错退回一格，答对进一格
  const stage = correct
    ? Math.min(existing.review_stage + 1, MASTER_STAGE)
    : Math.max(existing.review_stage - 1, 0);
  const mastered = stage >= MASTER_STAGE && correctCount >= MASTER_CORRECT ? 1 : 0;

  db.prepare(
    `UPDATE word_progress
       SET seen_count = ?, correct_count = ?, review_stage = ?, next_review_date = ?,
           mastered = ?, last_seen_at = ?
     WHERE profile_id = ? AND word_id = ?`,
  ).run(seen, correctCount, stage, dateAfter(stage, today), mastered, now, profileId, wordId);

  return getProgress(profileId, wordId);
}

function dateAfter(stage, fromDate) {
  const days = REVIEW_INTERVALS[Math.min(stage, REVIEW_INTERVALS.length - 1)] || 1;
  const d = new Date(`${fromDate}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export function getProgress(profileId, wordId) {
  const row = db
    .prepare('SELECT * FROM word_progress WHERE profile_id = ? AND word_id = ?')
    .get(profileId, wordId);
  if (!row) {
    return {
      seenCount: 0,
      correctCount: 0,
      reviewStage: 0,
      nextReviewDate: null,
      mastered: false,
    };
  }
  return {
    seenCount: row.seen_count,
    correctCount: row.correct_count,
    reviewStage: row.review_stage,
    nextReviewDate: row.next_review_date,
    mastered: Boolean(row.mastered),
  };
}

/** 今日词汇任务：到期复习优先，不足则补当前级别未学新词。 */
export function pickWordTask(profile, count = 5) {
  const today = logicalDate();
  const due = db
    .prepare(
      `SELECT w.* FROM words w
       JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
       WHERE w.family_id = ? AND w.status = 'active'
         AND p.mastered = 0
         AND p.next_review_date IS NOT NULL AND p.next_review_date <= ?
       ORDER BY p.next_review_date, w.level_id
       LIMIT ?`,
    )
    .all(profile.id, profile.family_id, today, count);

  const picked = due;
  if (picked.length < count) {
    const excludeIds = picked.map((w) => w.id);
    const fresh = db
      .prepare(
        `SELECT w.* FROM words w
         LEFT JOIN word_progress p ON p.word_id = w.id AND p.profile_id = ?
         WHERE w.family_id = ? AND w.status = 'active'
           AND p.word_id IS NULL
           AND w.level_id <= ?
           ${excludeIds.length ? `AND w.id NOT IN (${excludeIds.map(() => '?').join(',')})` : ''}
         ORDER BY w.level_id DESC, w.text
         LIMIT ?`,
      )
      .all(profile.id, profile.family_id, profile.current_level_id, ...excludeIds, count - picked.length);
    picked.push(...fresh);
  }

  return picked.map((row) => serializeWord(row));
}

/** 单词统计：已掌握 / 学习中 / 待复习。 */
export function wordStats(profileId, levelMax) {
  const levelFilter = levelMax ? 'AND w.level_id <= ?' : '';
  const params = levelMax ? [profileId, levelMax] : [profileId];

  const learned = db
    .prepare(
      `SELECT
        SUM(CASE WHEN p.mastered = 1 THEN 1 ELSE 0 END) AS mastered,
        SUM(CASE WHEN p.mastered = 0 AND p.seen_count > 0 THEN 1 ELSE 0 END) AS learning,
        SUM(CASE WHEN p.next_review_date <= ? AND p.mastered = 0 THEN 1 ELSE 0 END) AS due
       FROM word_progress p
       JOIN words w ON w.id = p.word_id AND w.status = 'active'
       WHERE p.profile_id = ? ${levelFilter}`,
    )
    .get(logicalDate(), ...params);

  const total = db
    .prepare(
      `SELECT COUNT(*) AS n FROM words w
       WHERE w.family_id = (SELECT family_id FROM profiles WHERE id = ?)
         AND w.status = 'active' ${levelFilter}`,
    )
    .get(...params).n;

  return {
    total,
    mastered: learned?.mastered || 0,
    learning: learned?.learning || 0,
    due: learned?.due || 0,
  };
}

export function setFavorite(profileId, wordId, favorite) {
  if (favorite) {
    db.prepare(
      'INSERT OR IGNORE INTO word_favorites (profile_id, word_id, created_at) VALUES (?, ?, ?)',
    ).run(profileId, wordId, nowIso());
  } else {
    db.prepare('DELETE FROM word_favorites WHERE profile_id = ? AND word_id = ?').run(
      profileId,
      wordId,
    );
  }
  return { favorite: Boolean(favorite) };
}

/** 今日收获：今天新接触或复习过的词。
 *
 * 用 UTC 区间比较而不是 `date(last_seen_at) = ?`：
 * last_seen_at 存 UTC，而「今天」是本地逻辑日；北京 0-8 点间两者差一天。
 */
export function todayHarvest(profileId, date = logicalDate()) {
  const { start, end } = localDayUtcRange(date);
  const rows = db
    .prepare(
      `SELECT w.*, p.seen_count, p.correct_count, p.review_stage
       FROM word_progress p
       JOIN words w ON w.id = p.word_id AND w.status = 'active'
       WHERE p.profile_id = ? AND p.last_seen_at >= ? AND p.last_seen_at < ?
       ORDER BY p.last_seen_at DESC
       LIMIT 50`,
    )
    .all(profileId, start, end);
  return rows.map((row) =>
    serializeWord(row, {
      seenCount: row.seen_count,
      correctCount: row.correct_count,
      reviewStage: row.review_stage,
    }),
  );
}

/* ---- 管理端 ---- */

export function createWord(familyId, body) {
  const now = nowIso();
  const id = body.id || uid('w');
  db.prepare(
    `INSERT INTO words (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
      image_url, audio_url, level_id, content_id, episode_id, at_sec, category, status, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?)`,
  ).run(
    id,
    familyId,
    body.kind === 'sentence' ? 'sentence' : 'word',
    String(body.text || '').trim(),
    String(body.phonetic || '').trim(),
    String(body.meaning || '').trim(),
    String(body.example || '').trim(),
    String(body.exampleMeaning || '').trim(),
    String(body.imageUrl || '').trim(),
    String(body.audioUrl || '').trim(),
    body.levelId ? Number(body.levelId) : null,
    body.contentId || null,
    body.episodeId || null,
    Number(body.atSec) || 0,
    String(body.category || '').trim(),
    now,
    now,
  );
  return getWord(id, familyId, '');
}

export function updateWord(wordId, familyId, body) {
  const existing = db.prepare('SELECT * FROM words WHERE id = ? AND family_id = ?').get(wordId, familyId);
  if (!existing) return null;
  const fields = [];
  const params = [];
  const map = {
    kind: 'kind',
    text: 'text',
    phonetic: 'phonetic',
    meaning: 'meaning',
    example: 'example',
    exampleMeaning: 'example_meaning',
    imageUrl: 'image_url',
    audioUrl: 'audio_url',
    levelId: 'level_id',
    contentId: 'content_id',
    episodeId: 'episode_id',
    atSec: 'at_sec',
    category: 'category',
    status: 'status',
  };
  for (const [key, column] of Object.entries(map)) {
    if (body[key] !== undefined) {
      fields.push(`${column} = ?`);
      params.push(body[key] === '' && key !== 'text' ? null : body[key]);
    }
  }
  if (!fields.length) return existing;
  fields.push('updated_at = ?');
  params.push(nowIso(), wordId, familyId);
  db.prepare(`UPDATE words SET ${fields.join(', ')} WHERE id = ? AND family_id = ?`).run(...params);
  return db.prepare('SELECT * FROM words WHERE id = ?').get(wordId);
}

export function archiveWord(wordId, familyId) {
  db.prepare("UPDATE words SET status = 'archived', updated_at = ? WHERE id = ? AND family_id = ?").run(
    nowIso(),
    wordId,
    familyId,
  );
}

export function wordCategories(familyId) {
  return db
    .prepare(
      `SELECT category, COUNT(*) AS n FROM words
       WHERE family_id = ? AND status = 'active' AND category != ''
       GROUP BY category ORDER BY n DESC`,
    )
    .all(familyId);
}
