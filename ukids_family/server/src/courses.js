/**
 * 阶段 2：课包（course）。
 *
 * 课包 = 一组按顺序解锁的剧集步骤 + 每步课后小测。
 * 用来承载「专题课」「自然拼读课」这类有教学顺序的内容。
 *
 * 解锁规则：
 *  - sequential：完成第 N 步才能进第 N+1 步
 *  - free：全部直接可播
 */
import { db } from './db.js';
import { nowIso } from './time.js';

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeCourse(row, extra = {}) {
  if (!row) return null;
  return {
    id: row.id,
    contentId: row.content_id,
    title: row.title,
    description: row.description,
    unlockMode: row.unlock_mode,
    status: row.status,
    stepCount: row.step_count || 0,
    ...extra,
  };
}

export function serializeStep(row, extra = {}) {
  if (!row) return null;
  let quiz = null;
  if (row.quiz_json) {
    try {
      quiz = JSON.parse(row.quiz_json);
    } catch {
      quiz = null;
    }
  }
  return {
    id: row.id,
    courseId: row.course_id,
    stepNo: row.step_no,
    title: row.title,
    episodeId: row.episode_id,
    episodeTitle: row.episode_title || null,
    quiz,
    passScore: row.pass_score,
    sort: row.sort,
    ...extra,
  };
}

/** 管理端：列出某内容的课包（含步骤）。 */
export function listCourses(contentId) {
  const rows = db
    .prepare(
      `SELECT c.*, (SELECT COUNT(*) FROM course_steps s WHERE s.course_id = c.id) AS step_count
       FROM courses c WHERE c.content_id = ? ORDER BY c.created_at`,
    )
    .all(contentId);
  return rows.map(serializeCourse);
}

export function getCourse(courseId) {
  const row = db.prepare('SELECT * FROM courses WHERE id = ?').get(courseId);
  if (!row) return null;
  const steps = db
    .prepare(
      `SELECT s.*, e.title AS episode_title,
        e.duration_sec, e.cover_url
       FROM course_steps s
       LEFT JOIN episodes e ON e.id = s.episode_id
       WHERE s.course_id = ?
       ORDER BY s.step_no, s.sort`,
    )
    .all(courseId)
    .map((s) => serializeStep(s, { durationSec: s.duration_sec || 0, coverUrl: s.cover_url || '' }));
  return serializeCourse(row, { steps });
}

export function createCourse(contentId, body) {
  const now = nowIso();
  const id = uid('course');
  db.prepare(
    `INSERT INTO courses (id, content_id, title, description, unlock_mode, status, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, 'active', ?, ?)`,
  ).run(
    id,
    contentId,
    String(body.title || '新课程').trim(),
    String(body.description || '').trim(),
    body.unlockMode === 'free' ? 'free' : 'sequential',
    now,
    now,
  );
  return getCourse(id);
}

export function updateCourse(courseId, body) {
  const row = db.prepare('SELECT * FROM courses WHERE id = ?').get(courseId);
  if (!row) return null;
  const map = { title: 'title', description: 'description', unlockMode: 'unlock_mode', status: 'status' };
  const fields = [];
  const params = [];
  for (const [k, col] of Object.entries(map)) {
    if (body[k] === undefined) continue;
    fields.push(`${col} = ?`);
    params.push(body[k]);
  }
  if (!fields.length) return getCourse(courseId);
  fields.push('updated_at = ?');
  params.push(nowIso(), courseId);
  db.prepare(`UPDATE courses SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  return getCourse(courseId);
}

export function archiveCourse(courseId) {
  return db
    .prepare("UPDATE courses SET status = 'archived', updated_at = ? WHERE id = ?")
    .run(nowIso(), courseId).changes > 0;
}

export function addStep(courseId, body) {
  const course = db.prepare('SELECT * FROM courses WHERE id = ?').get(courseId);
  if (!course) return { error: 'COURSE_NOT_FOUND' };

  if (body.episodeId) {
    const ep = db.prepare('SELECT id FROM episodes WHERE id = ?').get(String(body.episodeId));
    if (!ep) return { error: 'EPISODE_NOT_FOUND' };
  }
  const maxNo =
    db.prepare('SELECT COALESCE(MAX(step_no), 0) AS n FROM course_steps WHERE course_id = ?').get(courseId).n;
  const id = uid('step');
  db.prepare(
    `INSERT INTO course_steps (id, course_id, step_no, title, episode_id, quiz_json, pass_score, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    courseId,
    Number(body.stepNo) || maxNo + 1,
    String(body.title || `第 ${maxNo + 1} 步`).trim(),
    body.episodeId || null,
    body.quiz ? JSON.stringify(body.quiz) : '',
    Number(body.passScore) || 60,
    Number(body.sort) || (maxNo + 1) * 10,
    nowIso(),
  );
  return { id };
}

export function updateStep(stepId, body) {
  const row = db.prepare('SELECT * FROM course_steps WHERE id = ?').get(stepId);
  if (!row) return null;
  const fields = [];
  const params = [];
  if (body.title !== undefined) {
    fields.push('title = ?');
    params.push(String(body.title));
  }
  if (body.episodeId !== undefined) {
    fields.push('episode_id = ?');
    params.push(body.episodeId || null);
  }
  if (body.quiz !== undefined) {
    fields.push('quiz_json = ?');
    params.push(body.quiz ? JSON.stringify(body.quiz) : '');
  }
  if (body.passScore !== undefined) {
    fields.push('pass_score = ?');
    params.push(Number(body.passScore) || 60);
  }
  if (body.stepNo !== undefined) {
    fields.push('step_no = ?');
    params.push(Number(body.stepNo) || 1);
  }
  if (!fields.length) return row;
  params.push(stepId);
  db.prepare(`UPDATE course_steps SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  return db.prepare('SELECT * FROM course_steps WHERE id = ?').get(stepId);
}

export function deleteStep(stepId) {
  return db.prepare('DELETE FROM course_steps WHERE id = ?').run(stepId).changes > 0;
}

/**
 * 孩子端：取课包 + 该孩子的解锁状态。
 * 返回每一步带 unlocked / done 标记。
 */
export function courseForProfile(courseId, profileId) {
  const course = getCourse(courseId);
  if (!course) return null;

  const progress = db
    .prepare('SELECT * FROM course_progress WHERE profile_id = ? AND course_id = ?')
    .get(profileId, courseId);
  const doneSteps = progress?.step_no || 0;
  const isFree = course.unlockMode === 'free';

  const steps = course.steps.map((s) => {
    const unlocked = isFree || s.stepNo <= doneSteps + 1;
    const done = s.stepNo <= doneSteps;
    return { ...s, unlocked, done };
  });

  const completed = course.steps.length > 0 && doneSteps >= course.steps.length;
  return {
    ...course,
    steps,
    progress: {
      stepNo: doneSteps,
      status: completed ? 'completed' : 'in_progress',
      score: progress?.score || 0,
      totalSteps: course.steps.length,
      completedSteps: Math.min(doneSteps, course.steps.length),
      percent: course.steps.length
        ? Math.round((Math.min(doneSteps, course.steps.length) / course.steps.length) * 100)
        : 0,
    },
  };
}

/**
 * 完成某一步（服务端权威）。
 * 只允许完成已解锁的步骤，并按顺序推进。
 */
export function completeStep(courseId, profileId, stepNo, score = 0) {
  const steps = db
    .prepare('SELECT * FROM course_steps WHERE course_id = ? ORDER BY step_no')
    .all(courseId);
  if (!steps.length) return { error: 'NO_STEPS' };

  const course = db.prepare('SELECT * FROM courses WHERE id = ?').get(courseId);
  if (!course) return { error: 'COURSE_NOT_FOUND' };

  const existing = db
    .prepare('SELECT * FROM course_progress WHERE profile_id = ? AND course_id = ?')
    .get(profileId, courseId);
  const currentNo = existing?.step_no || 0;

  const target = Number(stepNo);
  if (!Number.isFinite(target) || target < 1 || target > steps.length) {
    return { error: 'INVALID_STEP' };
  }
  const unlocked = course.unlock_mode === 'free' || target <= currentNo + 1;
  if (!unlocked) return { error: 'STEP_LOCKED' };

  // 只前进不后退
  const nextNo = Math.max(currentNo, target);
  const completed = nextNo >= steps.length;
  const now = nowIso();

  if (existing) {
    db.prepare(
      `UPDATE course_progress SET step_no = ?, status = ?, score = MAX(score, ?), updated_at = ?
       WHERE profile_id = ? AND course_id = ?`,
    ).run(nextNo, completed ? 'completed' : 'in_progress', Number(score) || 0, now, profileId, courseId);
  } else {
    db.prepare(
      `INSERT INTO course_progress (profile_id, course_id, step_no, status, score, updated_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
    ).run(profileId, courseId, nextNo, completed ? 'completed' : 'in_progress', Number(score) || 0, now);
  }

  return { ok: true, stepNo: nextNo, completed };
}
