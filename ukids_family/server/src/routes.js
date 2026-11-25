import express from 'express';
import multer from 'multer';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config, DATA_DIR, UPLOAD_DIR, MEDIA_DIR, CLIENT_BUILD_DIR } from './config.js';
import { db, getFamily, getPrimaryUser } from './db.js';
import {
  authRequired,
  parentRequired,
  issueToken,
  issueParentToken,
  verifySecret,
  verifyToken,
  hashSecret,
} from './auth.js';
import * as learning from './learning.js';
import * as words from './words.js';
import * as speaking from './speaking.js';
import * as challenges from './challenges.js';
import * as collections from './collections.js';
import * as mediaVariants from './media_variants.js';
import * as courseSvc from './courses.js';
import * as growth from './growth.js';
import * as decorations from './decorations.js';
import * as enrichReport from './enrich_report.js';
import * as placement from './placement.js';
import * as dubbing from './dubbing.js';
import * as difficulty from './difficulty.js';
import * as recommend from './recommend.js';
import * as resources from './resources.js';
import {
  BACKUP_DIR,
  BACKUP_INTERVAL_H,
  BACKUP_KEEP,
  backupNow,
  lastBackupResult,
  listBackups,
} from './backup.js';
import {
  mimeFor,
  probeDuration,
  safeMediaPath,
  signMediaAccess,
  streamMedia,
  verifySessionMedia,
} from './media.js';
import { ossStatus, signedGetUrl, putObject } from './oss.js';
import { addDays, logicalDate, nowIso } from './time.js';

export const router = express.Router();
const wrap = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

function invalid(res, message, status = 400) {
  return res.status(status).json({ error: 'INVALID_REQUEST', message });
}

function notFound(res, message = '没有找到这条内容') {
  return res.status(404).json({ error: 'NOT_FOUND', message });
}

function validDate(value, fallback = logicalDate()) {
  if (!value) return fallback;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(String(value))) return fallback;
  const t = new Date(`${value}T00:00:00Z`);
  if (Number.isNaN(t.getTime())) return fallback;
  return String(value);
}

function asInt(value, min, max, fallback = 0) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(min, Math.min(max, Math.round(n)));
}

function cleanText(value, max = 2000) {
  return String(value ?? '').trim().slice(0, max);
}

function safeJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

const CONTENT_FORMS = ['series', 'film', 'audio_album', 'course', 'nursery'];
const AUDIO_SCENES = ['morning', 'bedtime', 'commute', 'review'];

function isParentVerified(req) {
  const token = req.headers['x-parent-token'];
  const data = verifyToken(token, 'parent');
  return Boolean(data && data.fid === req.auth?.fid);
}

function audit(req, action, detail = {}) {
  try {
    db.prepare(
      `INSERT INTO audit_log (id, family_id, user_id, action, detail, created_at) VALUES (?, ?, ?, ?, ?, ?)`,
    ).run(
      `aud_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`,
      req.auth.fid,
      req.auth.uid || null,
      action,
      JSON.stringify(detail).slice(0, 4000),
      nowIso(),
    );
  } catch {
    // Auditing must not break the user flow.
  }
}

function profileOrFail(req, res, explicitId) {
  // 注意：GET 请求没有 body，req.body 可能是 undefined，
  // 直接 req.body.profileId 会抛 TypeError。统一用可选链。
  const id =
    explicitId ||
    req.params?.profileId ||
    req.body?.profileId ||
    req.query?.profileId ||
    '';
  if (!id) {
    invalid(res, '缺少 profileId');
    return null;
  }
  const profile = learning.getProfile(id, req.auth.fid);
  if (!profile) {
    notFound(res, '没有找到这个孩子档案');
    return null;
  }
  return profile;
}

function taskWithFamily(taskId, familyId) {
  return db
    .prepare(
      `SELECT t.*, p.profile_id, p.plan_date, pr.family_id, pr.name AS profile_name
       FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
       JOIN profiles pr ON pr.id = p.profile_id
       WHERE t.id = ? AND pr.family_id = ?`,
    )
    .get(taskId, familyId);
}

function planForDate(profile, date) {
  if (date === logicalDate()) return learning.getPlan(profile, date);
  const plan = db
    .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
    .get(profile.id, date);
  return plan ? learning.serializePlan(plan) : null;
}

function subtitleTracksFor(episodeId, legacyUrl) {
  const rows = db
    .prepare('SELECT * FROM episode_subtitles WHERE episode_id = ? ORDER BY is_default DESC, created_at')
    .all(episodeId);
  const tracks = rows.map((r) => ({
    id: r.id,
    lang: r.lang,
    label: r.label || r.lang.toUpperCase(),
    url: r.url,
    isDefault: Boolean(r.is_default),
  }));
  if (tracks.length === 0 && legacyUrl) {
    tracks.push({
      id: `legacy_${episodeId}`,
      lang: 'zh',
      label: '默认字幕',
      url: legacyUrl,
      isDefault: true,
    });
  }
  return tracks;
}

function contentDetail(id, familyId, profileId, includeArchived = false) {
  const row = db
    .prepare(
      `SELECT c.*, l.external_code AS level_code, l.stage
       FROM contents c JOIN levels l ON l.id = c.level_id
       WHERE c.id = ? AND c.family_id = ?${includeArchived ? '' : " AND c.status = 'active'"}`,
    )
    .get(id, familyId);
  if (!row) return null;
  const episodes = db
    .prepare(
      `SELECT e.*,
        COALESCE(w.position_sec, 0) AS progress_sec,
        COALESCE(w.completed, 0) AS completed
       FROM episodes e
       LEFT JOIN watch_progress w ON w.episode_id = e.id AND w.profile_id = ?
       WHERE e.content_id = ? AND (? = 1 OR e.status = 'active')
       ORDER BY e.sort, e.episode_no`,
    )
    .all(profileId || '', row.id, includeArchived ? 1 : 0)
    .map((e) => ({
      id: e.id,
      title: e.title,
      episodeNo: e.episode_no,
      durationSec: e.duration_sec,
      coverUrl: e.cover_url || row.cover_url,
      status: e.status,
      progressSec: e.progress_sec,
      completed: Boolean(e.completed),
      mediaAvailable: Boolean(e.media_path || e.media_url),
      hasMedia: Boolean(e.media_path || e.media_url),
      isExternal: Boolean(e.media_url),
      subtitleUrl: e.subtitle_url || '',
      subtitles: subtitleTracksFor(e.id, e.subtitle_url),
      introEndSec: e.intro_end_sec || 0,
      outroStartSec: e.outro_start_sec || 0,
      seasonId: e.season_id || null,
    }));

  // 季信息：没有建档时退化为单一「默认季」，保证前端不用分支。
  const seasonRows = db
    .prepare(
      `SELECT * FROM seasons WHERE content_id = ? AND status = 'active' ORDER BY season_no`,
    )
    .all(row.id);
  const seasons = seasonRows.length
    ? seasonRows.map((s) => ({
        id: s.id,
        seasonNo: s.season_no,
        title: s.title,
        coverUrl: s.cover_url || row.cover_url,
        description: s.description,
        episodeCount: episodes.filter((e) => e.seasonId === s.id).length,
      }))
    : [
        {
          id: null,
          seasonNo: 1,
          title: '全季',
          coverUrl: row.cover_url,
          description: '',
          episodeCount: episodes.length,
        },
      ];
  const favorite = profileId
    ? Boolean(db.prepare('SELECT 1 FROM favorites WHERE profile_id = ? AND content_id = ?').get(profileId, id))
    : false;
  const progress = profileId
    ? db.prepare('SELECT * FROM content_progress WHERE profile_id = ? AND content_id = ?').get(profileId, id)
    : null;
  return {
    id: row.id,
    type: row.type,
    title: row.title,
    subtitle: row.subtitle,
    description: row.description,
    coverUrl: row.cover_url,
    levelId: row.level_id,
    levelCode: row.level_code,
    stage: row.stage,
    form: row.form || 'series',
    audioScene: row.audio_scene || '',
    uValue: row.u_value == null ? null : Number(row.u_value),
    uBreakdown: row.u_breakdown ? safeJson(row.u_breakdown) : null,
    // 阶段 2.3：剑桥对标文案（家长决策锚点）
    cambridge: difficulty.cambridgeFor(row.level_id),
    seasonCount: Number(row.season_count || 1),
    contentRole: row.content_role,
    ageMin: row.age_min,
    ageMax: row.age_max,
    language: row.language,
    difficulty: row.difficulty,
    category: row.category,
    tags: row.tags ? row.tags.split(',').filter(Boolean) : [],
    status: row.status,
    featured: Boolean(row.featured),
    favorite,
    viewCount: progress?.view_count || 0,
    lastViewedAt: progress?.last_viewed_at || null,
    episodes,
    episodeCount: episodes.filter((e) => e.status === 'active').length,
    seasons,
  };
}

function contentSummary(row, profileId) {
  return {
    id: row.id,
    type: row.type,
    title: row.title,
    subtitle: row.subtitle,
    description: row.description,
    coverUrl: row.cover_url,
    levelId: row.level_id,
    levelCode: row.level_code,
    stage: row.stage,
    form: row.form || 'series',
    audioScene: row.audio_scene || '',
    uValue: row.u_value == null ? null : Number(row.u_value),
    cambridge: difficulty.cambridgeFor(row.level_id),
    contentRole: row.content_role,
    ageMin: row.age_min,
    ageMax: row.age_max,
    language: row.language,
    category: row.category,
    tags: row.tags ? row.tags.split(',').filter(Boolean) : [],
    status: row.status,
    featured: Boolean(row.featured),
    episodeCount: row.episode_count || 0,
    favorite: Boolean(row.favorite),
    viewCount: row.view_count || 0,
  };
}

function playlistSummary(row) {
  return {
    id: row.id,
    name: row.name,
    description: row.description,
    coverUrl: row.cover_url,
    locked: Boolean(row.locked),
    itemCount: row.item_count || 0,
    totalDurationSec: row.total_duration_sec || 0,
    updatedAt: row.updated_at,
  };
}

function playlistDetail(playlist, profileId) {
  const items = db
    .prepare(
      `SELECT pi.sort AS item_sort, e.*, c.title AS content_title, c.type AS media_type,
              c.cover_url AS content_cover, c.language AS content_language,
              c.level_id, l.external_code AS level_code,
              COALESCE(w.position_sec, 0) AS progress_sec, COALESCE(w.completed, 0) AS completed
       FROM playlist_items pi
       JOIN episodes e ON e.id = pi.episode_id
       JOIN contents c ON c.id = e.content_id
       JOIN levels l ON l.id = c.level_id
       LEFT JOIN watch_progress w ON w.episode_id = e.id AND w.profile_id = ?
       WHERE pi.playlist_id = ? AND e.status = 'active' AND c.status = 'active'
       ORDER BY pi.sort, pi.created_at`,
    )
    .all(profileId || '', playlist.id)
    .map((e) => ({
      id: e.id,
      title: e.title,
      episodeNo: e.episode_no,
      durationSec: e.duration_sec,
      coverUrl: e.cover_url || e.content_cover,
      contentId: e.content_id,
      contentTitle: e.content_title,
      mediaType: e.media_type,
      language: e.content_language,
      levelId: e.level_id,
      levelCode: e.level_code,
      progressSec: e.progress_sec,
      completed: Boolean(e.completed),
      mediaAvailable: Boolean(e.media_path || e.media_url),
      subtitles: subtitleTracksFor(e.id, e.subtitle_url),
      introEndSec: e.intro_end_sec || 0,
      outroStartSec: e.outro_start_sec || 0,
    }));
  return {
    ...playlistSummary(playlist),
    items,
  };
}

function settingsMap(familyId) {
  const rows = db.prepare('SELECT key, value FROM settings WHERE family_id = ?').all(familyId);
  return Object.fromEntries(rows.map((r) => [r.key, r.value]));
}

function serializeFamily(family) {
  return { id: family.id, name: family.name, createdAt: family.created_at };
}

/* ------------------------------------------------------------------ */
/* Auth                                                                */
/* ------------------------------------------------------------------ */

const loginAttempts = new Map();
function loginKey(req, username) {
  return `${req.ip}:${String(username || '').toLowerCase()}`;
}
function rateLimited(key, max = 8, windowMs = 10 * 60 * 1000) {
  const now = Date.now();
  const entry = loginAttempts.get(key) || { count: 0, reset: now + windowMs };
  if (entry.reset < now) {
    loginAttempts.set(key, { count: 1, reset: now + windowMs });
    return false;
  }
  if (entry.count >= max) return true;
  entry.count += 1;
  loginAttempts.set(key, entry);
  return false;
}

router.post('/auth/login', (req, res) => {
  const username = cleanText(req.body.username, 64);
  const password = String(req.body.password || '');
  if (!username || !password) return invalid(res, '请输入账号和密码');
  if (rateLimited(loginKey(req, username))) {
    return res.status(429).json({ error: 'TOO_MANY_ATTEMPTS', message: '尝试次数过多，请 10 分钟后再试' });
  }
  const user = db
    .prepare('SELECT * FROM users WHERE lower(username) = lower(?) LIMIT 1')
    .get(username);
  if (!user || !verifySecret(password, user.password_hash)) {
    return res.status(401).json({ error: 'BAD_CREDENTIALS', message: '账号或密码不正确' });
  }
  loginAttempts.delete(loginKey(req, username));
  const family = db.prepare('SELECT * FROM families WHERE id = ?').get(user.family_id);
  const token = issueToken(user, family);
  const profiles = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(family.id)
    .map(learning.publicProfile);
  audit({ auth: { fid: family.id, uid: user.id } }, 'login', { username });
  res.json({
    token,
    user: { id: user.id, username: user.username, displayName: user.display_name, role: user.role },
    family: serializeFamily(family),
    profiles,
    settings: settingsMap(family.id),
  });
});

router.get('/auth/me', authRequired, (req, res) => {
  const family = getFamily();
  const user = db.prepare('SELECT * FROM users WHERE id = ?').get(req.auth.uid);
  if (!family || !user) return res.status(401).json({ error: 'UNAUTHORIZED', message: '登录已失效' });
  const profiles = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(family.id)
    .map(learning.publicProfile);
  res.json({
    user: { id: user.id, username: user.username, displayName: user.display_name, role: user.role },
    family: serializeFamily(family),
    profiles,
    settings: settingsMap(family.id),
    parentVerified: isParentVerified(req),
  });
});

router.post('/auth/parent-pin', authRequired, (req, res) => {
  const key = `pin:${req.ip}:${req.auth.fid}`;
  if (rateLimited(key, 6, 10 * 60 * 1000)) {
    return res.status(429).json({ error: 'TOO_MANY_ATTEMPTS', message: '尝试次数过多，请稍后再试' });
  }
  const family = getFamily();
  if (!family || family.id !== req.auth.fid) return res.status(401).json({ error: 'UNAUTHORIZED' });
  if (!verifySecret(String(req.body.pin || ''), family.pin_hash)) {
    return res.status(403).json({ error: 'WRONG_PIN', message: '家长密码不正确' });
  }
  loginAttempts.delete(key);
  res.json({ parentToken: issueParentToken(family.id), expiresInSec: 1800 });
});

router.post('/auth/change-password', authRequired, parentRequired, (req, res) => {
  const oldPassword = String(req.body.oldPassword || '');
  const newPassword = String(req.body.newPassword || '');
  if (newPassword.length < 6) return invalid(res, '新密码至少 6 位');
  const user = db.prepare('SELECT * FROM users WHERE id = ?').get(req.auth.uid);
  if (!user || !verifySecret(oldPassword, user.password_hash)) {
    return res.status(403).json({ error: 'BAD_CREDENTIALS', message: '原密码不正确' });
  }
  db.prepare('UPDATE users SET password_hash = ? WHERE id = ?').run(hashSecret(newPassword), user.id);
  audit(req, 'change_password', { userId: user.id });
  res.json({ ok: true });
});

/*
 * 阶段 5 · D1：双家长账号。
 *
 * 家庭版常见需求：爸爸、妈妈各用一个账号登录同一个家庭。
 * 两个账号共享全部家庭数据（档案/内容/计划/进度），
 * 家长 PIN 也是家庭级共用 —— 所以「第二个家长」不需要额外的权限模型，
 * 只是多一个能登录的用户名。
 *
 * 约束：
 *   - 最多 4 个家长账号（够用，且防止被当成通用账号池）
 *   - 不能删掉自己最后一个账号（否则把全家锁在门外）
 *   - 不能删掉最后一个家长
 *   - 用户名全库唯一（已有 UNIQUE 约束）
 */
const MAX_PARENT_USERS = 4;

function serializeUser(row) {
  return {
    id: row.id,
    username: row.username,
    displayName: row.display_name,
    role: row.role,
    createdAt: row.created_at,
  };
}

router.get('/family/parents', authRequired, parentRequired, (req, res) => {
  const rows = db
    .prepare("SELECT * FROM users WHERE family_id = ? AND role = 'parent' ORDER BY created_at")
    .all(req.auth.fid);
  res.json({
    items: rows.map(serializeUser),
    currentUserId: req.auth.uid,
    max: MAX_PARENT_USERS,
  });
});

router.post('/family/parents', authRequired, parentRequired, (req, res) => {
  const username = String(req.body?.username || '').trim();
  const password = String(req.body?.password || '');
  const displayName = cleanText(req.body?.displayName, 24) || username;

  if (!/^[A-Za-z0-9_.-]{3,24}$/.test(username)) {
    return invalid(res, '用户名 3–24 位，只能用字母、数字、_ . -');
  }
  if (password.length < 6) return invalid(res, '密码至少 6 位');

  const existing = db
    .prepare('SELECT id, family_id FROM users WHERE lower(username) = lower(?) LIMIT 1')
    .get(username);
  if (existing) return invalid(res, '这个用户名已经被占用了');

  const count = db
    .prepare("SELECT COUNT(*) AS n FROM users WHERE family_id = ? AND role = 'parent'")
    .get(req.auth.fid).n;
  if (count >= MAX_PARENT_USERS) {
    return invalid(res, `最多只能有 ${MAX_PARENT_USERS} 个家长账号`);
  }

  const id = `usr_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
  db.prepare(
    `INSERT INTO users (id, family_id, username, password_hash, display_name, role, created_at)
     VALUES (?, ?, ?, ?, ?, 'parent', ?)`,
  ).run(id, req.auth.fid, username, hashSecret(password), displayName, nowIso());

  const created = db.prepare('SELECT * FROM users WHERE id = ?').get(id);
  audit(req, 'parent_user_create', { userId: id, username });
  res.status(201).json(serializeUser(created));
});

router.patch('/family/parents/:userId', authRequired, parentRequired, (req, res) => {
  const target = db
    .prepare("SELECT * FROM users WHERE id = ? AND family_id = ? AND role = 'parent'")
    .get(String(req.params.userId), req.auth.fid);
  if (!target) return notFound(res, '没有找到这个家长账号');

  const fields = [];
  const params = [];

  if (req.body?.displayName !== undefined) {
    const name = cleanText(req.body.displayName, 24);
    if (!name) return invalid(res, '昵称不能为空');
    fields.push('display_name = ?');
    params.push(name);
  }
  if (req.body?.password !== undefined && req.body.password !== '') {
    const password = String(req.body.password);
    if (password.length < 6) return invalid(res, '密码至少 6 位');
    fields.push('password_hash = ?');
    params.push(hashSecret(password));
  }
  if (!fields.length) return invalid(res, '没有要修改的内容');

  params.push(target.id);
  db.prepare(`UPDATE users SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  const updated = db.prepare('SELECT * FROM users WHERE id = ?').get(target.id);
  audit(req, 'parent_user_update', { userId: target.id, fields: fields.length });
  res.json(serializeUser(updated));
});

router.delete('/family/parents/:userId', authRequired, parentRequired, (req, res) => {
  const targetId = String(req.params.userId);
  if (targetId === req.auth.uid) {
    return invalid(res, '不能删除自己正在用的账号');
  }
  const target = db
    .prepare("SELECT * FROM users WHERE id = ? AND family_id = ? AND role = 'parent'")
    .get(targetId, req.auth.fid);
  if (!target) return notFound(res, '没有找到这个家长账号');

  const count = db
    .prepare("SELECT COUNT(*) AS n FROM users WHERE family_id = ? AND role = 'parent'")
    .get(req.auth.fid).n;
  if (count <= 1) return invalid(res, '至少要保留一个家长账号');

  db.prepare('DELETE FROM users WHERE id = ?').run(targetId);
  audit(req, 'parent_user_delete', { userId: targetId });
  res.json({ deleted: true });
});

/*
 * 阶段 5 · D2：家庭主页。
 *
 * 一个接口把「这个家现在怎么样」一次吐出来，给家长端首页用：
 *   - 家庭信息、家长人数
 *   - 每个孩子的今日概览（学习时长/完成度/待复习词/开口次数）
 *   - 本周全家伙同数据
 *   - 最近需要关注的事（安静时段、额度告急、未完成计划）
 *
 * 只读聚合，不做任何写操作。不需要家长验证 —— 家长端登录后就能看。
 */
router.get('/family/overview', authRequired, (req, res) => {
  const family = getFamily();
  if (!family) return notFound(res, '家庭不存在');
  const fid = req.auth.fid;
  const today = logicalDate();

  const profiles = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(fid);

  const children = profiles.map((profile) => {
    // 今日计划：用 getPlan()（内部会 ensurePlan 再 serialize）
    let serialized = null;
    try {
      serialized = learning.getPlan(profile, today);
    } catch {
      serialized = null;
    }

    let videoQuota = { usedSec: 0, remainingSec: -1 };
    let audioQuota = { usedSec: 0, remainingSec: -1 };
    try {
      const snap = learning.quotaSnapshot(profile.id, today);
      videoQuota = snap.video || videoQuota;
      audioQuota = snap.audio || audioQuota;
    } catch {
      /* 取不到就用全 0 */
    }

    let wordsDue = 0;
    try {
      wordsDue = words.wordStats(profile.id, profile.current_level_id).due || 0;
    } catch {
      wordsDue = 0;
    }

    let speakStats = { count: 0, avgScore: 0 };
    try {
      speakStats = speaking.speakingStats(profile.id, today);
    } catch {
      speakStats = { count: 0, avgScore: 0 };
    }

    let house = null;
    try {
      house = growth.houseOverview(profile);
    } catch {
      house = null;
    }

    return {
      profile: learning.publicProfile(profile),
      plan: serialized
        ? {
            requiredDone: serialized.requiredDone,
            requiredCount: serialized.requiredCount,
            progressPct: serialized.progressPct,
            status: serialized.status || '',
          }
        : null,
      videoMin: Math.round((videoQuota.usedSec / 60) * 10) / 10,
      audioMin: Math.round((audioQuota.usedSec / 60) * 10) / 10,
      remainingVideoMin: videoQuota.remainingSec >= 0
        ? Math.round((videoQuota.remainingSec / 60) * 10) / 10
        : -1,
      quotaExhausted: videoQuota.remainingSec === 0 && audioQuota.remainingSec === 0,
      wordsDue,
      speakingCount: speakStats.count,
      speakingAvg: speakStats.avgScore,
      treeLevel: house?.treeLevel || 0,
      coins: house?.coins || 0,
    };
  });

  // 本周全家伙同
  let weekVideoMin = 0;
  let weekAudioMin = 0;
  let weekCompletedDays = 0;
  for (const profile of profiles) {
    try {
      const report = learning.weeklyReport(profile, today);
      const totals = report?.totals || {};
      weekVideoMin += (Number(totals.videoSec) || 0) / 60;
      weekAudioMin += (Number(totals.audioSec) || 0) / 60;
      // weeklyReport 没有 completedDays，用「有任务的天数且都完成」自算
      const days = report?.days || [];
      weekCompletedDays += days.filter(
        (d) => Number(d.requiredCount) > 0 && Number(d.requiredDone) === Number(d.requiredCount),
      ).length;
    } catch {
      /* 单个孩子出错不影响全家 */
    }
  }

  // 需要关注的事
  const alerts = [];
  for (const child of children) {
    const name = child.profile.name;
    if (child.quotaExhausted) {
      alerts.push({ level: 'warn', profileId: child.profile.id, message: `${name} 今天的时长已经用完` });
    }
    if (child.plan && child.plan.requiredCount > 0 && child.plan.requiredDone < child.plan.requiredCount) {
      alerts.push({
        level: 'info',
        profileId: child.profile.id,
        message: `${name} 还有 ${child.plan.requiredCount - child.plan.requiredDone} 个任务没完成`,
      });
    }
    if (child.wordsDue > 10) {
      alerts.push({
        level: 'info',
        profileId: child.profile.id,
        message: `${name} 有 ${child.wordsDue} 个单词等着复习`,
      });
    }
  }

  const parentCount = db
    .prepare("SELECT COUNT(*) AS n FROM users WHERE family_id = ? AND role = 'parent'")
    .get(fid).n;

  res.json({
    family: serializeFamily(family),
    date: today,
    parentCount,
    childCount: children.length,
    children,
    week: {
      videoMin: Math.round(weekVideoMin * 10) / 10,
      audioMin: Math.round(weekAudioMin * 10) / 10,
      completedDays: weekCompletedDays,
    },
    alerts,
  });
});

router.post('/auth/change-parent-pin', authRequired, parentRequired, (req, res) => {
  const oldPin = String(req.body.oldPin || '');
  const newPin = String(req.body.newPin || '');
  if (!/^\d{4,8}$/.test(newPin)) return invalid(res, '新家长密码需要 4–8 位数字');
  const family = getFamily();
  if (!family || !verifySecret(oldPin, family.pin_hash)) {
    return res.status(403).json({ error: 'WRONG_PIN', message: '原家长密码不正确' });
  }
  db.prepare('UPDATE families SET pin_hash = ? WHERE id = ?').run(hashSecret(newPin), family.id);
  audit(req, 'change_parent_pin', { familyId: family.id });
  res.json({ ok: true });
});

// 忘记家长 PIN 时，用登录密码重置；不需要旧的 PIN。
router.post('/auth/reset-parent-pin', authRequired, (req, res) => {
  const password = String(req.body.password || '');
  const newPin = String(req.body.newPin || '');
  if (!/^\d{4,8}$/.test(newPin)) return invalid(res, '新家长密码需要 4–8 位数字');
  const user = db.prepare('SELECT * FROM users WHERE id = ?').get(req.auth.uid);
  const family = getFamily();
  if (!user || !family || family.id !== req.auth.fid) return res.status(401).json({ error: 'UNAUTHORIZED' });
  if (!verifySecret(password, user.password_hash)) {
    return res.status(403).json({ error: 'BAD_CREDENTIALS', message: '登录密码不正确' });
  }
  db.prepare('UPDATE families SET pin_hash = ? WHERE id = ?').run(hashSecret(newPin), family.id);
  audit(req, 'reset_parent_pin', { familyId: family.id });
  res.json({ ok: true, parentToken: issueParentToken(family.id), expiresInSec: 1800 });
});

router.patch('/family', authRequired, parentRequired, (req, res) => {
  const name = cleanText(req.body.name, 40);
  if (!name) return invalid(res, '家庭名称不能为空');
  const family = getFamily();
  if (!family) return notFound(res, '家庭不存在');
  db.prepare('UPDATE families SET name = ? WHERE id = ?').run(name, family.id);
  audit(req, 'family_rename', { name });
  res.json({ family: serializeFamily({ ...family, name }) });
});

/*
 * 阶段 5 · D6：令牌撤销。
 *
 * access 令牌是无状态的，服务端不存 session，所以撤销靠「版本号」：
 * families.token_version 递增后，所有 tv 字段与之不符的令牌立即失效。
 * 当前这个请求的令牌也会失效，所以响应里不给新令牌 —— 前端拿到
 * TOKEN_REVOKED 后应当回登录页。
 */
router.post('/family/revoke-tokens', authRequired, parentRequired, (req, res) => {
  const family = getFamily();
  if (!family) return notFound(res, '家庭不存在');
  const next = Number(family.token_version || 0) + 1;
  db.prepare('UPDATE families SET token_version = ? WHERE id = ?').run(next, family.id);
  audit(req, 'family_revoke_tokens', { tokenVersion: next });
  res.json({
    ok: true,
    tokenVersion: next,
    message: '已让所有设备退出登录',
  });
});

// 查当前令牌版本：前端可用来判断「本机令牌是否还有效」。
router.get('/family/token-version', authRequired, (req, res) => {
  const family = getFamily();
  if (!family) return notFound(res, '家庭不存在');
  res.json({
    tokenVersion: Number(family.token_version || 0),
    tokenVersionOfCurrent: Number(req.auth.tv || 0),
  });
});

/*
 * 阶段 5 · D7：数据库备份管理（只给家长看，不暴露文件内容）。
 * 备份文件本身就包含全部家庭数据，所以下载接口要求家长验证。
 */
router.get('/admin/backups', authRequired, parentRequired, (req, res) => {
  res.json({
    dir: BACKUP_DIR,
    intervalHours: BACKUP_INTERVAL_H,
    keep: BACKUP_KEEP,
    last: lastBackupResult(),
    items: listBackups(),
  });
});

router.post('/admin/backups', authRequired, parentRequired, (req, res) => {
  const result = backupNow();
  if (!result.ok) return res.status(500).json({ error: 'BACKUP_FAILED', message: `备份失败：${result.error}` });
  audit(req, 'backup.create', { file: result.file });
  res.status(201).json(result);
});

// 下载某一份备份。文件名做白名单校验，防目录穿越。
router.get('/admin/backups/:name', authRequired, parentRequired, (req, res) => {
  const name = String(req.params.name || '');
  if (!/^sprout-[0-9T\-]+\.db$/.test(name)) return invalid(res, '备份文件名不合法');
  const full = path.join(BACKUP_DIR, name);
  if (!full.startsWith(BACKUP_DIR) || !fs.existsSync(full)) return notFound(res, '没有这份备份');
  audit(req, 'backup.download', { file: name });
  res.download(full, name);
});

/*
 * 阶段 5 · D4：意见反馈。
 *
 * 家庭版没有云端，所以「反馈」不走提交到服务器，而是生成一份可导出的
 * 文本报告：家长把遇到的问题 + 自动附上的诊断信息写进一个包，
 * 直接发给人帮忙看。
 *
 *   POST /api/feedback    { content, category?, includeDiagnostics? }
 *      → 返回 {id, text}，text 是可直接粘贴/保存的纯文本
 *   GET  /api/feedback            历史反馈列表（存在数据库里，便于事后回看）
 *   GET  /api/feedback/:id        取单条反馈全文
 */
const FEEDBACK_CATEGORIES = ['bug', 'suggestion', 'content', 'other'];

router.post('/feedback', authRequired, (req, res) => {
  const content = cleanText(req.body?.content, 4000);
  if (!content) return invalid(res, '请先写点内容');
  const category = FEEDBACK_CATEGORIES.includes(String(req.body?.category))
    ? String(req.body.category)
    : 'other';
  const includeDiagnostics = req.body?.includeDiagnostics !== false;

  const now = nowIso();
  const id = `fb_${crypto.randomBytes(8).toString('hex')}`;

  // 拼一份纯文本，直接能发给帮忙看的人
  const lines = [];
  lines.push(`【${config.appName} 反馈】${now}`);
  lines.push(`类别：${category}`);
  lines.push(`家庭：${getFamily()?.name || req.auth.fid}`);
  lines.push('');
  lines.push('=== 问题描述 ===');
  lines.push(content);

  if (includeDiagnostics) {
    lines.push('');
    lines.push('=== 环境信息 ===');
    lines.push(`服务版本：1.0.0`);
    lines.push(`存储模式：${config.storageMode}`);
    lines.push(`时区：${config.timezone}`);
    lines.push(`运行时长：${Math.round(process.uptime())} 秒`);
    lines.push(`Node：${process.version}`);
    lines.push(`平台：${process.platform} ${process.arch}`);
    try {
      const fid = req.auth.fid;
      const counts = {
        profiles: db.prepare('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0').get(fid).n,
        contents: db.prepare("SELECT COUNT(*) AS n FROM contents WHERE family_id = ? AND status = 'active'").get(fid).n,
        episodes: db
          .prepare(
            "SELECT COUNT(*) AS n FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? AND e.status = 'active'",
          )
          .get(fid).n,
      };
      lines.push(`档案 ${counts.profiles} 个 / 内容 ${counts.contents} 个 / 节目 ${counts.episodes} 集`);
    } catch {
      /* 取不到就不写 */
    }
    const backups = listBackups();
    lines.push(`备份：${backups.length} 份${backups.length ? `（最新 ${backups[0].name}）` : ''}`);
  }

  const text = lines.join('\n');

  // 存一份，便于回看；表不存在就跳过（极旧库）
  try {
    db.prepare(
      `INSERT INTO feedback (id, family_id, user_id, category, content, diagnostics, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ).run(id, req.auth.fid, req.auth.uid, category, content, includeDiagnostics ? text : '', now);
  } catch {
    /* 不影响返回 */
  }

  audit(req, 'feedback.create', { id, category });
  res.status(201).json({ id, category, text, at: now });
});

router.get('/feedback', authRequired, (req, res) => {
  let items = [];
  try {
    items = db
      .prepare(
        `SELECT id, category, content, created_at FROM feedback
         WHERE family_id = ? ORDER BY created_at DESC LIMIT 50`,
      )
      .all(req.auth.fid)
      .map((r) => ({
        id: r.id,
        category: r.category,
        content: r.content,
        createdAt: r.created_at,
      }));
  } catch {
    items = [];
  }
  res.json({ items });
});

router.get('/feedback/:id', authRequired, (req, res) => {
  let row = null;
  try {
    row = db
      .prepare('SELECT * FROM feedback WHERE id = ? AND family_id = ?')
      .get(String(req.params.id), req.auth.fid);
  } catch {
    row = null;
  }
  if (!row) return notFound(res, '没有找到这条反馈');
  res.json({
    id: row.id,
    category: row.category,
    content: row.content,
    diagnostics: row.diagnostics || '',
    createdAt: row.created_at,
  });
});

/*
 * 阶段 5 · D5：家庭数据重置。
 *
 * 两个层级，都是不可逆的，所以都要：
 *   1. 家长验证（parentRequired）
 *   2. 请求体里带确认短语，防误点
 *
 *   POST /api/family/reset-progress   确认短语：重置进度
 *     - 清孩子的学习进度（播放/观看/单词/录音/任务/计划/成长/装饰）
 *     - 保留：账号、家庭设置、内容库（家长辛苦传的视频不能没）
 *
 *   POST /api/family/reset-all        确认短语：清空全部
 *     - 在上面基础上再清内容库与媒体引用（磁盘文件不删，只清数据库记录）
 *     - 保留：账号与家庭设置
 *
 * 返回每一张表删了多少行，方便家长确认到底清了多少东西。
 */
const PROGRESS_TABLES = [
  'play_sessions',
  'watch_progress',
  'content_progress',
  'daily_tasks',
  'daily_plans',
  'word_progress',
  'word_favorites',
  'recordings',
  'level_challenges',
  'gacha_pulls',
  'profile_decorations',
  'coin_ledger',
  'badges_earned',
  'course_step_progress',
  'quota_usage',
  'quota_overrides',
  'content_restrictions',
  'practice_logs',
];

const CONTENT_TABLES = [
  'collection_items',
  'collections',
  'course_steps',
  'courses',
  'episode_subtitles',
  'episode_media',
  'seasons',
  'episodes',
  'contents',
  'words',
];

/** 按外键依赖顺序删表，返回 {表名: 删除行数}。 */
function wipeTables(tables, fid) {
  const counts = {};
  for (const table of tables) {
    try {
      // 先看表是否存在（旧库可能没有新表）
      const exists = db
        .prepare("SELECT 1 AS x FROM sqlite_master WHERE type='table' AND name = ?")
        .get(table);
      if (!exists) continue;
      const cols = db.prepare(`PRAGMA table_info(${table})`).all().map((c) => c.name);
      let stmt;
      if (cols.includes('family_id')) {
        stmt = db.prepare(`DELETE FROM ${table} WHERE family_id = ?`);
      } else if (cols.includes('profile_id')) {
        stmt = db.prepare(
          `DELETE FROM ${table} WHERE profile_id IN (SELECT id FROM profiles WHERE family_id = ?)`,
        );
      } else if (cols.includes('content_id')) {
        stmt = db.prepare(
          `DELETE FROM ${table} WHERE content_id IN (SELECT id FROM contents WHERE family_id = ?)`,
        );
      } else if (cols.includes('episode_id')) {
        stmt = db.prepare(
          `DELETE FROM ${table} WHERE episode_id IN (
             SELECT e.id FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ?)`,
        );
      } else {
        continue;
      }
      const result = stmt.run(fid);
      counts[table] = Number(result.changes || 0);
    } catch (e) {
      counts[table] = `error: ${String(e.message || e).slice(0, 80)}`;
    }
  }
  return counts;
}

router.post('/family/reset-progress', authRequired, parentRequired, (req, res) => {
  const phrase = String(req.body?.confirm || '');
  if (phrase !== '重置进度') {
    return invalid(res, '请输入确认短语「重置进度」');
  }
  const fid = req.auth.fid;
  const counts = wipeTables(PROGRESS_TABLES, fid);
  audit(req, 'family_reset_progress', { tables: Object.keys(counts).length });
  const total = Object.values(counts).reduce(
    (sum, n) => sum + (typeof n === 'number' ? n : 0),
    0,
  );
  res.json({ ok: true, scope: 'progress', total, counts });
});

router.post('/family/reset-all', authRequired, parentRequired, (req, res) => {
  const phrase = String(req.body?.confirm || '');
  if (phrase !== '清空全部') {
    return invalid(res, '请输入确认短语「清空全部」');
  }
  const fid = req.auth.fid;
  // 先清进度（依赖内容表），再清内容
  const progress = wipeTables(PROGRESS_TABLES, fid);
  const content = wipeTables(CONTENT_TABLES, fid);
  const counts = { ...progress, ...content };
  audit(req, 'family_reset_all', { tables: Object.keys(counts).length });
  const total = Object.values(counts).reduce(
    (sum, n) => sum + (typeof n === 'number' ? n : 0),
    0,
  );
  res.json({ ok: true, scope: 'all', total, counts });
});

/*
 * 阶段 5 · D3：网络诊断。
 *
 * 家里部署最常见的问题是「孩子端说网络不好，但不知道卡在哪」。
 * 这个接口把能自检的东西一次性吐出来：数据库、媒体目录、上传目录、
 * 备份目录、存储模式、OSS 配置、客户端构建产物。
 *
 * 不需要家长验证：内容里不含任何隐私，只是环境健康度，
 * 方便排障时直接截图发给帮忙看的人。
 */
router.get('/diagnostics', authRequired, (req, res) => {
  const checks = [];
  const push = (key, label, ok, detail) => checks.push({ key, label, ok, detail: detail || '' });

  // 1) 数据库可读
  let dbOk = false;
  let dbDetail = '';
  try {
    const row = db.prepare('SELECT COUNT(*) AS n FROM families').get();
    dbOk = Boolean(row);
    dbDetail = `${row?.n ?? 0} 个家庭`;
  } catch (e) {
    dbDetail = String(e.message || e);
  }
  push('database', '数据库', dbOk, dbDetail);

  // 2) 媒体目录
  let mediaOk = false;
  let mediaDetail = '';
  try {
    mediaOk = fs.existsSync(MEDIA_DIR);
    if (mediaOk) {
      const entries = fs.readdirSync(MEDIA_DIR);
      mediaDetail = `${entries.length} 个子目录`;
    } else {
      mediaDetail = '目录不存在';
    }
  } catch (e) {
    mediaDetail = String(e.message || e);
  }
  push('media', '媒体目录', mediaOk, mediaDetail);

  // 3) 上传目录可写
  let uploadOk = false;
  let uploadDetail = '';
  try {
    if (fs.existsSync(UPLOAD_DIR)) {
      const probe = path.join(UPLOAD_DIR, `.health-${Date.now()}`);
      fs.writeFileSync(probe, 'ok');
      fs.unlinkSync(probe);
      uploadOk = true;
      uploadDetail = '可写';
    } else {
      uploadDetail = '目录不存在';
    }
  } catch (e) {
    uploadDetail = String(e.message || e);
  }
  push('uploads', '上传目录可写', uploadOk, uploadDetail);

  // 4) 备份
  const backups = listBackups();
  const last = lastBackupResult();
  push(
    'backup',
    '数据库备份',
    backups.length > 0 && last?.ok !== false,
    backups.length
      ? `${backups.length} 份，最新 ${backups[0].name}`
      : '还没有备份',
  );

  // 5) 客户端构建产物
  const clientIndex = path.join(CLIENT_BUILD_DIR, 'index.html');
  const clientOk = fs.existsSync(clientIndex);
  push('client', '客户端构建产物', clientOk, clientOk ? '已构建' : '未构建（flutter build web）');

  // 6) 存储模式
  const oss = ossStatus();
  push(
    'storage',
    '存储模式',
    true,
    config.storageMode === 'oss'
      ? oss.configured
        ? 'OSS（已配置）'
        : 'OSS（配置不完整）'
      : '本地磁盘',
  );

  // 7) 并发上限（方便确认家长设置是否生效）
  push(
    'concurrent',
    '同时播放上限',
    true,
    `${learning.concurrentLimitFor(req.auth.fid)} 台`,
  );

  // 8) 当前家庭数据量
  let counts = { profiles: 0, contents: 0, episodes: 0 };
  try {
    const fid = req.auth.fid;
    counts = {
      profiles: db.prepare('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0').get(fid).n,
      contents: db.prepare("SELECT COUNT(*) AS n FROM contents WHERE family_id = ? AND status = 'active'").get(fid).n,
      episodes: db
        .prepare(
          "SELECT COUNT(*) AS n FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? AND e.status = 'active'",
        )
        .get(fid).n,
    };
  } catch {
    /* 计数失败不影响诊断结果 */
  }

  const allOk = checks.every((c) => c.ok);
  res.json({
    ok: allOk,
    at: nowIso(),
    server: {
      app: config.appName,
      version: '1.0.0',
      storage: config.storageMode,
      timezone: config.timezone,
      uptimeSec: Math.round(process.uptime()),
    },
    counts,
    checks,
  });
});

/* ------------------------------------------------------------------ */
/* Profiles                                                            */
/* ------------------------------------------------------------------ */

router.get('/profiles', authRequired, (req, res) => {
  const rows = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(req.auth.fid);
  res.json({ items: rows.map(learning.publicProfile) });
});

router.post('/profiles', authRequired, parentRequired, (req, res) => {
  const name = cleanText(req.body.name, 24);
  if (!name) return invalid(res, '请填写孩子昵称');
  const levelId = asInt(req.body.currentLevelId || req.body.levelId || 1, 1, 24, 1);
  if (!learning.getLevel(levelId)) return invalid(res, '级别不存在');
  const birthDate = /^\d{4}-\d{2}-\d{2}$/.test(String(req.body.birthDate || '')) ? req.body.birthDate : null;
  const id = `child_${crypto.randomUUID().replace(/-/g, '').slice(0, 12)}`;
  const now = nowIso();
  db.prepare(
    `INSERT INTO profiles (id, family_id, name, avatar, color, birth_date, current_level_id, stars, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)`,
  ).run(
    id,
    req.auth.fid,
    name,
    cleanText(req.body.avatar, 8) || '🌱',
    cleanText(req.body.color, 16) || '#F4A261',
    birthDate,
    levelId,
    now,
    now,
  );
  const profile = learning.getProfile(id, req.auth.fid);
  learning.getRules(id);
  audit(req, 'profile_create', { profileId: id, name });
  res.status(201).json({ profile: learning.publicProfile(profile) });
});

router.patch('/profiles/:profileId', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const fields = [];
  const params = [];
  if (req.body.name !== undefined) {
    const name = cleanText(req.body.name, 24);
    if (!name) return invalid(res, '昵称不能为空');
    fields.push('name = ?');
    params.push(name);
  }
  if (req.body.avatar !== undefined) {
    fields.push('avatar = ?');
    params.push(cleanText(req.body.avatar, 8) || '🌱');
  }
  if (req.body.color !== undefined) {
    fields.push('color = ?');
    params.push(cleanText(req.body.color, 16) || '#F4A261');
  }
  if (req.body.birthDate !== undefined) {
    fields.push('birth_date = ?');
    params.push(/^\d{4}-\d{2}-\d{2}$/.test(String(req.body.birthDate)) ? req.body.birthDate : null);
  }
  if (req.body.currentLevelId !== undefined || req.body.levelId !== undefined) {
    const levelId = asInt(req.body.currentLevelId ?? req.body.levelId, 1, 24, profile.current_level_id);
    if (!learning.getLevel(levelId)) return invalid(res, '级别不存在');
    fields.push('current_level_id = ?');
    params.push(levelId);
  }
  if (fields.length === 0) return res.json({ profile: learning.publicProfile(profile) });
  fields.push('updated_at = ?');
  params.push(nowIso(), profile.id);
  db.prepare(`UPDATE profiles SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  const updated = learning.getProfile(profile.id, req.auth.fid);
  audit(req, 'profile_update', { profileId: profile.id });
  res.json({ profile: learning.publicProfile(updated) });
});

router.delete('/profiles/:profileId', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const count = db.prepare('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0').get(req.auth.fid).n;
  if (count <= 1) return invalid(res, '至少保留一个孩子档案');
  db.prepare('UPDATE profiles SET archived = 1, updated_at = ? WHERE id = ?').run(nowIso(), profile.id);
  audit(req, 'profile_archive', { profileId: profile.id });
  res.json({ ok: true });
});

router.get('/profiles/:profileId/home', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(learning.getHome(profile));
});

router.get('/profiles/:profileId/stats', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(learning.profileStats(profile));
});

router.get('/profiles/:profileId/settings', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const rows = db.prepare('SELECT key, value FROM profile_settings WHERE profile_id = ?').all(profile.id);
  res.json({
    settings: Object.fromEntries(rows.map((r) => [r.key, r.value])),
    familySettings: settingsMap(req.auth.fid),
  });
});

router.put('/profiles/:profileId/settings', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const incoming = req.body.settings || req.body;
  const allowed = [
    'only_english',
    'autoplay_next',
    'show_subtitles',
    'allow_subtitle_toggle',
    'default_speed',
    'repeat_mode',
    'subtitle_lang',
    'skip_intro',
    'skip_outro',
    'audio_background',
    'home_playlist_id',
    'daily_stages',
  ];
  const VALID_STAGES = ['watch', 'listen', 'word', 'speak'];
  for (const key of allowed) {
    if (incoming[key] === undefined) continue;
    let value = incoming[key];
    // daily_stages 是 JSON 数组，需要宽松处理：接受数组或 JSON 字符串。
    if (key === 'daily_stages') {
      let arr = value;
      if (typeof value === 'string') {
        try {
          arr = JSON.parse(value);
        } catch {
          continue;
        }
      }
      if (!Array.isArray(arr)) continue;
      const filtered = arr.map((s) => String(s)).filter((s) => VALID_STAGES.includes(s));
      if (filtered.length === 0) continue;
      value = JSON.stringify(filtered);
      db.prepare(
        `INSERT INTO profile_settings (profile_id, key, value) VALUES (?, ?, ?)
         ON CONFLICT(profile_id, key) DO UPDATE SET value = excluded.value`,
      ).run(profile.id, key, value);
      continue;
    }
    db.prepare(
      `INSERT INTO profile_settings (profile_id, key, value) VALUES (?, ?, ?)
       ON CONFLICT(profile_id, key) DO UPDATE SET value = excluded.value`,
    ).run(profile.id, key, cleanText(value, 32));
  }
  audit(req, 'profile_settings_update', { profileId: profile.id });
  const rows = db.prepare('SELECT key, value FROM profile_settings WHERE profile_id = ?').all(profile.id);
  res.json({ settings: Object.fromEntries(rows.map((r) => [r.key, r.value])) });
});

router.get('/profiles/:profileId/restrictions', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const rows = db
    .prepare(
      `SELECT c.*, l.external_code AS level_code, l.stage,
        (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count,
        0 AS favorite, 0 AS view_count, r.reason, r.created_at AS restricted_at
       FROM content_restrictions r
       JOIN contents c ON c.id = r.content_id
       JOIN levels l ON l.id = c.level_id
       WHERE r.profile_id = ?
       ORDER BY r.created_at DESC`,
    )
    .all(profile.id);
  res.json({
    items: rows.map((row) => ({
      ...contentSummary(row, profile.id),
      reason: row.reason || '',
      restrictedAt: row.restricted_at,
    })),
  });
});

router.post('/profiles/:profileId/restrictions', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const contentId = cleanText(req.body.contentId, 64);
  const content = db
    .prepare('SELECT id FROM contents WHERE id = ? AND family_id = ? AND status = ?')
    .get(contentId, req.auth.fid, 'active');
  if (!content) return notFound(res, '没有找到这条内容');
  db.prepare(
    `INSERT INTO content_restrictions (profile_id, content_id, reason, created_at) VALUES (?, ?, ?, ?)
     ON CONFLICT(profile_id, content_id) DO UPDATE SET reason = excluded.reason`,
  ).run(profile.id, contentId, cleanText(req.body.reason, 120), nowIso());
  audit(req, 'content_restriction_add', { profileId: profile.id, contentId });
  res.status(201).json({ ok: true });
});

router.delete('/profiles/:profileId/restrictions/:contentId', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  db.prepare('DELETE FROM content_restrictions WHERE profile_id = ? AND content_id = ?').run(
    profile.id,
    req.params.contentId,
  );
  audit(req, 'content_restriction_remove', { profileId: profile.id, contentId: req.params.contentId });
  res.json({ ok: true });
});

/* ------------------------------------------------------------------ */
/* Family playlists                                                    */
/* ------------------------------------------------------------------ */

function playlistOrFail(req, res) {
  const row = db
    .prepare(
      `SELECT p.*, (SELECT COUNT(*) FROM playlist_items i WHERE i.playlist_id = p.id) AS item_count,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM playlist_items i
          JOIN episodes e ON e.id = i.episode_id WHERE i.playlist_id = p.id) AS total_duration_sec
       FROM playlists p WHERE p.id = ? AND p.family_id = ?`,
    )
    .get(req.params.playlistId, req.auth.fid);
  if (!row) {
    notFound(res, '没有找到这个播单');
    return null;
  }
  return row;
}

router.get('/playlists', authRequired, (req, res) => {
  const parent = isParentVerified(req);
  const rows = db
    .prepare(
      `SELECT p.*, (SELECT COUNT(*) FROM playlist_items i WHERE i.playlist_id = p.id) AS item_count,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM playlist_items i
          JOIN episodes e ON e.id = i.episode_id WHERE i.playlist_id = p.id) AS total_duration_sec
       FROM playlists p WHERE p.family_id = ? ${parent ? '' : 'AND p.locked = 0'}
       ORDER BY p.updated_at DESC`,
    )
    .all(req.auth.fid);
  res.json({ items: rows.map(playlistSummary) });
});

router.post('/playlists', authRequired, parentRequired, (req, res) => {
  const name = cleanText(req.body.name, 40);
  if (!name) return invalid(res, '请填写播单名称');
  const id = `pl_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
  const now = nowIso();
  db.prepare(
    `INSERT INTO playlists (id, family_id, name, description, cover_url, locked, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    req.auth.fid,
    name,
    cleanText(req.body.description, 200),
    cleanText(req.body.coverUrl, 500),
    req.body.locked === true || req.body.locked === '1' ? 1 : 0,
    now,
    now,
  );
  audit(req, 'playlist_create', { playlistId: id, name });
  const row = playlistOrFail({ ...req, params: { playlistId: id } }, res);
  if (row) res.status(201).json({ playlist: playlistDetail(row, '') });
});

router.patch('/playlists/:playlistId', authRequired, parentRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  const fields = [];
  const params = [];
  if (req.body.name !== undefined) {
    const name = cleanText(req.body.name, 40);
    if (!name) return invalid(res, '播单名称不能为空');
    fields.push('name = ?');
    params.push(name);
  }
  if (req.body.description !== undefined) {
    fields.push('description = ?');
    params.push(cleanText(req.body.description, 200));
  }
  if (req.body.coverUrl !== undefined) {
    fields.push('cover_url = ?');
    params.push(cleanText(req.body.coverUrl, 500));
  }
  if (req.body.locked !== undefined) {
    fields.push('locked = ?');
    params.push(req.body.locked === true || req.body.locked === '1' ? 1 : 0);
  }
  if (fields.length > 0) {
    fields.push('updated_at = ?');
    params.push(nowIso(), playlist.id);
    db.prepare(`UPDATE playlists SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  }
  audit(req, 'playlist_update', { playlistId: playlist.id });
  res.json({ playlist: playlistDetail(playlistOrFail(req, res), '') });
});

router.delete('/playlists/:playlistId', authRequired, parentRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  db.prepare('DELETE FROM playlists WHERE id = ?').run(playlist.id);
  audit(req, 'playlist_delete', { playlistId: playlist.id });
  res.json({ ok: true });
});

router.get('/playlists/:playlistId', authRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  if (playlist.locked && !isParentVerified(req)) {
    return res.status(403).json({ error: 'PLAYLIST_LOCKED', message: '这个播单需要家长解锁' });
  }
  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  let profile = null;
  if (profileId) {
    profile = learning.getProfile(profileId, req.auth.fid);
    if (!profile) return notFound(res, '没有找到这个孩子档案');
  }
  const detail = playlistDetail(playlist, profileId);
  if (profile) {
    detail.items = detail.items.filter((item) =>
      learning.contentAllowedForProfile(profile, {
        id: item.contentId,
        status: 'active',
        language: item.language,
        levelId: item.levelId,
      }),
    );
    detail.itemCount = detail.items.length;
    detail.totalDurationSec = detail.items.reduce((sum, item) => sum + (item.durationSec || 0), 0);
  }
  res.json({ playlist: detail });
});

router.post('/playlists/:playlistId/items', authRequired, parentRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  const count = db.prepare('SELECT COUNT(*) AS n FROM playlist_items WHERE playlist_id = ?').get(playlist.id).n;
  if (count >= 500) return invalid(res, '一个播单最多 500 集');
  const episodeIds = [];
  if (req.body.episodeId) episodeIds.push(cleanText(req.body.episodeId, 80));
  if (req.body.contentId) {
    const rows = db
      .prepare(
        `SELECT e.id FROM episodes e JOIN contents c ON c.id = e.content_id
         WHERE c.id = ? AND c.family_id = ? AND c.status = 'active' AND e.status = 'active'
         ORDER BY e.sort, e.episode_no`,
      )
      .all(cleanText(req.body.contentId, 80), req.auth.fid);
    episodeIds.push(...rows.map((r) => r.id));
  }
  if (episodeIds.length === 0) return invalid(res, '请选择要加入的节目');
  let sort = db.prepare('SELECT COALESCE(MAX(sort), 0) AS n FROM playlist_items WHERE playlist_id = ?').get(playlist.id).n;
  let added = 0;
  for (const episodeId of episodeIds) {
    const episode = db
      .prepare(
        `SELECT e.id FROM episodes e JOIN contents c ON c.id = e.content_id
         WHERE e.id = ? AND c.family_id = ? AND e.status = 'active' AND c.status = 'active'`,
      )
      .get(episodeId, req.auth.fid);
    if (!episode) continue;
    sort += 10;
    const result = db
      .prepare(
        `INSERT OR IGNORE INTO playlist_items (playlist_id, episode_id, sort, created_at) VALUES (?, ?, ?, ?)`,
      )
      .run(playlist.id, episodeId, sort, nowIso());
    if (result.changes > 0) added += 1;
  }
  db.prepare('UPDATE playlists SET updated_at = ? WHERE id = ?').run(nowIso(), playlist.id);
  audit(req, 'playlist_add_items', { playlistId: playlist.id, added });
  res.status(201).json({ ok: true, added, playlist: playlistDetail(playlistOrFail(req, res), '') });
});

router.delete('/playlists/:playlistId/items/:episodeId', authRequired, parentRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  db.prepare('DELETE FROM playlist_items WHERE playlist_id = ? AND episode_id = ?').run(
    playlist.id,
    req.params.episodeId,
  );
  db.prepare('UPDATE playlists SET updated_at = ? WHERE id = ?').run(nowIso(), playlist.id);
  audit(req, 'playlist_remove_item', { playlistId: playlist.id, episodeId: req.params.episodeId });
  res.json({ ok: true });
});

router.put('/playlists/:playlistId/order', authRequired, parentRequired, (req, res) => {
  const playlist = playlistOrFail(req, res);
  if (!playlist) return;
  const ids = Array.isArray(req.body.episodeIds) ? req.body.episodeIds.map((id) => cleanText(id, 80)) : [];
  const valid = new Set(
    db.prepare('SELECT episode_id FROM playlist_items WHERE playlist_id = ?').all(playlist.id).map((r) => r.episode_id),
  );
  let sort = 0;
  for (const id of ids) {
    if (!valid.has(id)) continue;
    sort += 10;
    db.prepare('UPDATE playlist_items SET sort = ? WHERE playlist_id = ? AND episode_id = ?').run(sort, playlist.id, id);
  }
  db.prepare('UPDATE playlists SET updated_at = ? WHERE id = ?').run(nowIso(), playlist.id);
  audit(req, 'playlist_reorder', { playlistId: playlist.id });
  res.json({ ok: true });
});

/* ------------------------------------------------------------------ */
/* Levels / contents / discovery                                       */
/* ------------------------------------------------------------------ */

router.get('/levels', authRequired, (req, res) => {
  const contentCounts = db
    .prepare("SELECT level_id, COUNT(*) AS n FROM contents WHERE family_id = ? AND status = 'active' GROUP BY level_id")
    .all(req.auth.fid);
  const counts = new Map(contentCounts.map((r) => [r.level_id, r.n]));
  res.json({
    items: learning.getLevels().map((l) => ({ ...l, contentCount: counts.get(l.id) || 0 })),
  });
});

router.get('/contents', authRequired, (req, res) => {
  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  let profile = null;
  if (profileId) {
    profile = learning.getProfile(profileId, req.auth.fid);
    if (!profile) return notFound(res, '没有找到这个孩子档案');
  }
  const includeAll = req.query.status === 'all' && isParentVerified(req);
  const where = ['c.family_id = ?'];
  const params = [profileId, profileId, req.auth.fid];
  if (includeAll) {
    if (req.query.status && req.query.status !== 'all') {
      where.push('c.status = ?');
      params.push(String(req.query.status));
    }
  } else {
    where.push("c.status = 'active'");
  }
  if (req.query.type) {
    if (!['video', 'audio'].includes(String(req.query.type))) return invalid(res, 'type 只能是 video 或 audio');
    where.push('c.type = ?');
    params.push(String(req.query.type));
  }
  if (req.query.levelId) {
    where.push('c.level_id = ?');
    params.push(asInt(req.query.levelId, 1, 24, 1));
  }
  if (req.query.levelMax) {
    where.push('c.level_id <= ?');
    params.push(asInt(req.query.levelMax, 1, 24, 24));
  }
  if (req.query.role) {
    if (!['core', 'expand'].includes(String(req.query.role))) return invalid(res, 'role 只能是 core 或 expand');
    where.push('c.content_role = ?');
    params.push(String(req.query.role));
  }
  if (req.query.form) {
    const forms = String(req.query.form).split(',').map((s) => s.trim()).filter(Boolean);
    const allowed = ['series', 'film', 'audio_album', 'course', 'nursery'];
    if (!forms.every((f) => allowed.includes(f))) return invalid(res, 'form 只能是 series / film / audio_album / course / nursery');
    where.push(`c.form IN (${forms.map(() => '?').join(',')})`);
    params.push(...forms);
  }
  if (req.query.audioScene) {
    where.push('c.audio_scene = ?');
    params.push(String(req.query.audioScene));
  }
  if (req.query.category) {
    where.push('c.category = ?');
    params.push(String(req.query.category));
  }
  const q = cleanText(req.query.q, 64);
  if (q) {
    where.push('(c.title LIKE ? OR c.subtitle LIKE ? OR c.description LIKE ? OR c.tags LIKE ?)');
    const like = `%${q}%`;
    params.push(like, like, like, like);
  }
  if (req.query.favorite === '1' && profileId) {
    where.push('f.content_id IS NOT NULL');
  }
  if (req.query.levelOnly === '1' && profile) {
    where.push('c.level_id <= ?');
    params.push(profile.current_level_id);
  }
  if (profile && !isParentVerified(req)) {
    if (learning.onlyEnglishEnabled(profile)) {
      where.push("lower(c.language) LIKE '%en%'");
    }
    if (learning.browseLevelLimited(profile)) {
      where.push('c.level_id <= ?');
      params.push(profile.current_level_id);
    }
    const restricted = learning.restrictedContentIds(profile.id);
    if (restricted.length > 0) {
      where.push(`c.id NOT IN (${restricted.map(() => '?').join(',')})`);
      params.push(...restricted);
    }
  }
  const limit = asInt(req.query.limit, 1, 100, 24);
  const offset = asInt(req.query.offset, 0, 100000, 0);
  const sortParams = [];
  let order = 'c.level_id, c.featured DESC, c.created_at DESC';
  if (profile) {
    order = 'ABS(c.level_id - ?), c.featured DESC, c.created_at DESC';
    sortParams.push(profile.current_level_id);
  }
  const sql = `SELECT c.*, l.external_code AS level_code, l.stage,
      (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count,
      COALESCE(cp.view_count, 0) AS view_count,
      CASE WHEN f.content_id IS NULL THEN 0 ELSE 1 END AS favorite
     FROM contents c
     JOIN levels l ON l.id = c.level_id
     LEFT JOIN content_progress cp ON cp.content_id = c.id AND cp.profile_id = ?
     LEFT JOIN favorites f ON f.content_id = c.id AND f.profile_id = ?
     WHERE ${where.join(' AND ')}
     ORDER BY ${order} LIMIT ? OFFSET ?`;
  const rows = db.prepare(sql).all(...params, ...sortParams, limit + 1, offset);
  const hasMore = rows.length > limit;
  const items = rows.slice(0, limit).map((row) => contentSummary(row, profileId));
  const total = db
    .prepare(
      `SELECT COUNT(*) AS n FROM contents c
       LEFT JOIN favorites f ON f.content_id = c.id AND f.profile_id = ?
       WHERE ${where.join(' AND ')}`,
    )
    .get(...[profileId, ...params.slice(2)]).n;
  res.json({ items, total, hasMore, limit, offset });
});

router.get('/contents/:contentId', authRequired, (req, res) => {
  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  const profile = profileId ? learning.getProfile(profileId, req.auth.fid) : null;
  if (profileId && !profile) {
    return notFound(res, '没有找到这个孩子档案');
  }
  const detail = contentDetail(req.params.contentId, req.auth.fid, profileId, isParentVerified(req));
  if (!detail) return notFound(res, '没有找到这条内容');
  if (detail.status !== 'active' && !isParentVerified(req)) return notFound(res, '没有找到这条内容');
  if (profile && !isParentVerified(req) && !learning.contentAllowedForProfile(profile, detail)) {
    return notFound(res, '这条内容当前不可用');
  }
  res.json(detail);
});

router.get('/categories', authRequired, (req, res) => {
  const rows = db
    .prepare(
      `SELECT category, type, form, COUNT(*) AS n FROM contents
       WHERE family_id = ? AND status = 'active' GROUP BY category, type, form ORDER BY n DESC`,
    )
    .all(req.auth.fid);
  const scenes = db
    .prepare(
      `SELECT audio_scene, COUNT(*) AS n FROM contents
       WHERE family_id = ? AND status = 'active' AND audio_scene != '' GROUP BY audio_scene ORDER BY n DESC`,
    )
    .all(req.auth.fid);
  res.json({ items: rows, audioScenes: scenes });
});

/* -------------------------------------------------------------------------- */
/* 阶段 1：单词卡 / 词句库                                                     */
/* -------------------------------------------------------------------------- */

function wordProfileOrFail(req, res, explicitId) {
  const profileId = explicitId || req.query.profileId || req.body?.profileId;
  if (!profileId) {
    invalid(res, '缺少 profileId');
    return null;
  }
  const profile = learning.getProfile(String(profileId), req.auth.fid);
  if (!profile) {
    notFound(res, '没有找到这个孩子档案');
    return null;
  }
  return profile;
}

router.get('/words', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const data = words.listWords(profile.family_id, profile.id, {
    levelId: req.query.levelId ? Number(req.query.levelId) : null,
    levelMax: req.query.levelMax ? Number(req.query.levelMax) : null,
    contentId: req.query.contentId,
    kind: req.query.kind,
    category: req.query.category,
    q: req.query.q,
    favorite: req.query.favorite === '1',
    dueOnly: req.query.due === '1',
    limit: req.query.limit,
    offset: req.query.offset,
  });
  res.json(data);
});

router.get('/words/stats', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  res.json(words.wordStats(profile.id, profile.current_level_id));
});

router.get('/words/categories', authRequired, (req, res) => {
  res.json({ items: words.wordCategories(req.auth.fid) });
});

router.get('/words/harvest', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  res.json({ items: words.todayHarvest(profile.id, validDate(req.query.date)) });
});

router.get('/words/:wordId', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const word = words.getWord(req.params.wordId, profile.family_id, profile.id);
  if (!word) return notFound(res, '没有找到这个单词');
  res.json(word);
});

router.post('/words/:wordId/review', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const word = words.getWord(req.params.wordId, profile.family_id, profile.id);
  if (!word) return notFound(res, '没有找到这个单词');
  const correct = req.body?.correct === true || req.body?.correct === 'true';
  const progress = words.reviewWord(profile.id, req.params.wordId, correct);
  res.json({ wordId: req.params.wordId, correct, ...progress });
});

router.post('/words/:wordId/favorite', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const favorite = req.body?.favorite !== false;
  res.json(words.setFavorite(profile.id, req.params.wordId, favorite));
});

router.get('/profiles/:profileId/words', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(words.listWords(profile.family_id, profile.id, {
    levelMax: req.query.levelMax ? Number(req.query.levelMax) : null,
    favorite: req.query.favorite === '1',
    dueOnly: req.query.due === '1',
    q: req.query.q,
    limit: req.query.limit,
    offset: req.query.offset,
  }));
});

/* ---- 跟读录音 ---- */

const audioUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 12 * 1024 * 1024 },
});

router.post(
  '/recordings',
  authRequired,
  audioUpload.single('audio'),
  wrap(async (req, res) => {
    const profile = wordProfileOrFail(req, res);
    if (!profile) return;
    if (!req.file || !req.file.buffer?.length) return invalid(res, '没有收到录音文件');

    const ext = path.extname(req.file.originalname || '').replace('.', '') || 'webm';
    const meta = {};
    if (req.body?.peak !== undefined) meta.peak = Number(req.body.peak);
    if (req.body?.silenceRatio !== undefined) meta.silenceRatio = Number(req.body.silenceRatio);

    const recording = speaking.saveRecording(profile.id, {
      wordId: req.body?.wordId || null,
      episodeId: req.body?.episodeId || null,
      targetText: req.body?.targetText || '',
      buffer: req.file.buffer,
      ext,
      durationMs: Number(req.body?.durationMs) || 0,
      meta,
    });
    res.status(201).json(recording);
  }),
);

router.get('/recordings', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  res.json({ items: speaking.listRecordings(profile.id, Number(req.query.limit) || 50) });
});

router.get('/recordings/:recordingId/audio', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const found = speaking.getRecordingFile(profile.id, req.params.recordingId);
  if (!found) return notFound(res, '没有找到这段录音');
  res.sendFile(path.resolve(found.filePath));
});

router.delete('/recordings/:recordingId', authRequired, (req, res) => {
  const profile = wordProfileOrFail(req, res);
  if (!profile) return;
  const ok = speaking.deleteRecording(profile.id, req.params.recordingId);
  if (!ok) return notFound(res, '没有找到这段录音');
  res.json({ deleted: true });
});

router.get('/profiles/:profileId/speaking/stats', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(speaking.speakingStats(profile.id, validDate(req.query.date)));
});

/* ---- 晋级挑战 ---- */

router.get('/profiles/:profileId/challenges', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({ items: challenges.listChallenges(profile.id) });
});

/* ---- 阶段 E1：入门测级 ---- */

/** 取题库（不含答案）。家长先用这个渲染。 */
router.get('/placement/questions', authRequired, (req, res) => {
  const bands = placement.buildQuestions(req.auth.fid);
  if (!bands.length) return invalid(res, '词库里还没有词，先去上传单词再测级');
  res.json({
    bands: placement.publicQuestions(bands),
    totalQuestions: bands.reduce((s, b) => s + b.questions.length, 0),
  });
});

/**
 * 提交答案，返回建议级别。
 * body: { profileId?, answers: [{wordId, answer}] }
 * 不直接改孩子级别 —— 家长确认后再走 PATCH /profiles/:id。
 */
router.post('/placement/score', authRequired, (req, res) => {
  const answers = Array.isArray(req.body?.answers) ? req.body.answers : [];
  if (!answers.length) return invalid(res, '至少要答一题');

  const result = placement.scoreAnswers(req.auth.fid, answers);
  if (result.error === 'NO_QUESTIONS') return invalid(res, '词库里还没有词，先去上传单词再测级');

  const level = learning.getLevel(result.suggestedLevelId);
  let resultId = null;

  // 带 profileId 才存记录（兼容「先测不绑孩子」的场景）
  const profileId = req.body?.profileId ? cleanText(req.body.profileId, 64) : '';
  if (profileId) {
    const profile = db
      .prepare('SELECT * FROM profiles WHERE id = ? AND family_id = ?')
      .get(profileId, req.auth.fid);
    if (!profile) return notFound(res, '没有找到这个孩子');
    resultId = placement.saveResult(profile.id, req.auth.fid, result);
    audit(req, 'placement_score', { profileId: profile.id, percent: result.percent });
  }

  res.json({
    id: resultId,
    ...result,
    suggestedLevelCode: level?.external_code || '',
    suggestedLevelName: level?.name || '',
  });
});

/** 历史测级记录。 */
router.get('/profiles/:profileId/placement', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({ items: placement.listResults(profile.id, Number(req.query.limit) || 10) });
});

router.get('/profiles/:profileId/challenges/check', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({ challenge: challenges.checkLevelChallenge(profile) });
});

router.post('/challenges/:challengeId/decide', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const accept = req.body?.accept === true || req.body?.accept === 'true';
  const result = challenges.decideChallenge(profile, req.params.challengeId, accept);
  if (!result.ok) return invalid(res, result.reason || '处理失败');
  audit(req, accept ? 'challenge.accept' : 'challenge.decline', {
    profileId: profile.id,
    challengeId: req.params.challengeId,
  });
  res.json(result);
});

/* ---- 管理端单词 ---- */

router.get('/admin/words', authRequired, parentRequired, (req, res) => {
  const where = ['family_id = ?'];
  const params = [req.auth.fid];
  if (req.query.status && req.query.status !== 'all') {
    where.push('status = ?');
    params.push(String(req.query.status));
  }
  if (req.query.levelId) {
    where.push('level_id = ?');
    params.push(Number(req.query.levelId));
  }
  if (req.query.kind) {
    where.push('kind = ?');
    params.push(String(req.query.kind));
  }
  const q = String(req.query.q || '').trim();
  if (q) {
    where.push('(text LIKE ? OR meaning LIKE ?)');
    params.push(`%${q}%`, `%${q}%`);
  }
  const rows = db
    .prepare(`SELECT * FROM words WHERE ${where.join(' AND ')} ORDER BY level_id, text LIMIT 500`)
    .all(...params);
  res.json({ items: rows.map((r) => words.serializeWord(r)) });
});

router.post('/admin/words', authRequired, parentRequired, (req, res) => {
  const text = String(req.body?.text || '').trim();
  if (!text) return invalid(res, '单词文本不能为空');
  const created = words.createWord(req.auth.fid, req.body);
  audit(req, 'word.create', { wordId: created.id });
  res.status(201).json(created);
});

router.patch('/admin/words/:wordId', authRequired, parentRequired, (req, res) => {
  const updated = words.updateWord(req.params.wordId, req.auth.fid, req.body || {});
  if (!updated) return notFound(res, '没有找到这个单词');
  audit(req, 'word.update', { wordId: req.params.wordId });
  res.json(words.serializeWord(updated));
});

router.delete('/admin/words/:wordId', authRequired, parentRequired, (req, res) => {
  words.archiveWord(req.params.wordId, req.auth.fid);
  audit(req, 'word.archive', { wordId: req.params.wordId });
  res.json({ archived: true });
});

/* ---- 季 ---- */

router.get('/admin/contents/:contentId/seasons', authRequired, parentRequired, (req, res) => {
  const rows = db
    .prepare('SELECT * FROM seasons WHERE content_id = ? ORDER BY season_no')
    .all(req.params.contentId);
  res.json({
    items: rows.map((s) => ({
      id: s.id,
      contentId: s.content_id,
      seasonNo: s.season_no,
      title: s.title,
      coverUrl: s.cover_url,
      description: s.description,
      status: s.status,
    })),
  });
});

router.post('/admin/contents/:contentId/seasons', authRequired, parentRequired, (req, res) => {
  const content = db
    .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
    .get(req.params.contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');

  const nextNo =
    db.prepare('SELECT COALESCE(MAX(season_no), 0) AS n FROM seasons WHERE content_id = ?').get(content.id).n + 1;
  const id = `season_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
  db.prepare(
    `INSERT INTO seasons (id, content_id, season_no, title, cover_url, description, status, created_at)
     VALUES (?, ?, ?, ?, ?, ?, 'active', ?)`,
  ).run(
    id,
    content.id,
    asInt(req.body?.seasonNo, 1, 99, nextNo),
    cleanText(req.body?.title, 60) || `第 ${nextNo} 季`,
    cleanText(req.body?.coverUrl, 300),
    cleanText(req.body?.description, 500),
    nowIso(),
  );
  audit(req, 'season.create', { contentId: content.id, seasonId: id });
  res.status(201).json(db.prepare('SELECT * FROM seasons WHERE id = ?').get(id));
});

router.patch('/admin/seasons/:seasonId', authRequired, parentRequired, (req, res) => {
  const row = db.prepare('SELECT * FROM seasons WHERE id = ?').get(req.params.seasonId);
  if (!row) return notFound(res, '没有找到这一季');
  const fields = [];
  const params = [];
  if (req.body?.title !== undefined) {
    fields.push('title = ?');
    params.push(cleanText(req.body.title, 60));
  }
  if (req.body?.coverUrl !== undefined) {
    fields.push('cover_url = ?');
    params.push(cleanText(req.body.coverUrl, 300));
  }
  if (req.body?.description !== undefined) {
    fields.push('description = ?');
    params.push(cleanText(req.body.description, 500));
  }
  if (req.body?.status !== undefined && ['active', 'archived'].includes(req.body.status)) {
    fields.push('status = ?');
    params.push(req.body.status);
  }
  if (!fields.length) return res.json(row);
  params.push(req.params.seasonId);
  db.prepare(`UPDATE seasons SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  audit(req, 'season.update', { seasonId: req.params.seasonId });
  res.json(db.prepare('SELECT * FROM seasons WHERE id = ?').get(req.params.seasonId));
});

router.delete('/admin/seasons/:seasonId', authRequired, parentRequired, (req, res) => {
  db.prepare('UPDATE episodes SET season_id = NULL WHERE season_id = ?').run(req.params.seasonId);
  const r = db.prepare('DELETE FROM seasons WHERE id = ?').run(req.params.seasonId);
  if (!r.changes) return notFound(res, '没有找到这一季');
  audit(req, 'season.delete', { seasonId: req.params.seasonId });
  res.json({ deleted: true });
});

router.patch('/admin/episodes/:episodeId/season', authRequired, parentRequired, (req, res) => {
  const seasonId = req.body?.seasonId ? String(req.body.seasonId) : null;
  if (seasonId) {
    const season = db.prepare('SELECT id FROM seasons WHERE id = ?').get(seasonId);
    if (!season) return notFound(res, '没有找到这一季');
  }
  const r = db.prepare('UPDATE episodes SET season_id = ? WHERE id = ?').run(seasonId, req.params.episodeId);
  if (!r.changes) return notFound(res, '没有找到这一集');
  audit(req, 'episode.set_season', { episodeId: req.params.episodeId, seasonId });
  res.json({ episodeId: req.params.episodeId, seasonId });
});

/* ---- 主题合集 ---- */

router.get('/collections', authRequired, (req, res) => {
  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  let profile = null;
  if (profileId) {
    profile = learning.getProfile(profileId, req.auth.fid);
    if (!profile) return notFound(res, '没有找到这个孩子档案');
  }
  const list = collections.listCollections(req.auth.fid);
  // 带 profile 时顺便算一下过滤后的真实数量
  const items = profile
    ? list.map((c) => {
        const detail = collections.getCollection(c.id, req.auth.fid, profile);
        return { ...c, itemCount: detail?.itemCount ?? 0 };
      })
    : list;
  res.json({ items });
});

router.get('/collections/:collectionId', authRequired, (req, res) => {
  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  const profile = profileId ? learning.getProfile(profileId, req.auth.fid) : null;
  if (profileId && !profile) return notFound(res, '没有找到这个孩子档案');
  const detail = collections.getCollection(req.params.collectionId, req.auth.fid, profile);
  if (!detail) return notFound(res, '没有找到这个主题');
  if (detail.status !== 'active' && !isParentVerified(req)) return notFound(res, '没有找到这个主题');
  res.json(detail);
});

router.get('/admin/collections', authRequired, parentRequired, (req, res) => {
  res.json({ items: collections.listCollections(req.auth.fid, { includeArchived: true }) });
});

router.post('/admin/collections', authRequired, parentRequired, (req, res) => {
  const title = String(req.body?.title || '').trim();
  if (!title) return invalid(res, '主题名称不能为空');
  const created = collections.createCollection(req.auth.fid, req.body || {});
  audit(req, 'collection.create', { collectionId: created.id });
  res.status(201).json(collections.serializeCollection(created));
});

router.patch('/admin/collections/:collectionId', authRequired, parentRequired, (req, res) => {
  const updated = collections.updateCollection(req.params.collectionId, req.auth.fid, req.body || {});
  if (!updated) return notFound(res, '没有找到这个主题');
  audit(req, 'collection.update', { collectionId: req.params.collectionId });
  res.json(collections.serializeCollection(updated));
});

router.delete('/admin/collections/:collectionId', authRequired, parentRequired, (req, res) => {
  const changed = collections.archiveCollection(req.params.collectionId, req.auth.fid);
  if (!changed) return notFound(res, '没有找到这个主题');
  audit(req, 'collection.archive', { collectionId: req.params.collectionId });
  res.json({ archived: true });
});

router.post('/admin/collections/:collectionId/items', authRequired, parentRequired, (req, res) => {
  const result = collections.addItem(req.params.collectionId, req.auth.fid, {
    contentId: req.body?.contentId,
    episodeId: req.body?.episodeId,
  });
  if (result.error === 'COLLECTION_NOT_FOUND') return notFound(res, '没有找到这个主题');
  if (result.error === 'EPISODE_NOT_FOUND') return notFound(res, '没有找到这一集');
  if (result.error === 'CONTENT_NOT_FOUND') return notFound(res, '没有找到这条内容');
  if (result.error === 'ITEM_REQUIRED') return invalid(res, '需要提供 contentId 或 episodeId');
  if (result.error === 'ALREADY_IN_COLLECTION') return invalid(res, '这个内容已经在这个主题里了');
  audit(req, 'collection.add_item', { collectionId: req.params.collectionId, itemId: result.id });
  res.status(201).json(result);
});

router.delete('/admin/collections/:collectionId/items/:itemId', authRequired, parentRequired, (req, res) => {
  const ok = collections.removeItem(req.params.collectionId, req.auth.fid, req.params.itemId);
  if (!ok) return notFound(res, '没有找到这个条目');
  audit(req, 'collection.remove_item', { collectionId: req.params.collectionId });
  res.json({ removed: true });
});

router.put('/admin/collections/:collectionId/order', authRequired, parentRequired, (req, res) => {
  const ids = Array.isArray(req.body?.itemIds) ? req.body.itemIds.map(String) : [];
  if (!ids.length) return invalid(res, 'itemIds 不能为空');
  const ok = collections.reorderItems(req.params.collectionId, req.auth.fid, ids);
  if (!ok) return notFound(res, '没有找到这个主题');
  audit(req, 'collection.reorder', { collectionId: req.params.collectionId });
  res.json({ ok: true });
});

/* ---- 阶段 2：剧集多版本媒体 ---- */

router.get('/episodes/:episodeId/media', authRequired, (req, res) => {
  res.json({
    items: mediaVariants.listForEpisode(req.params.episodeId),
    options: mediaVariants.playbackOptions(req.params.episodeId),
  });
});

/**
 * 阶段 E3：取某一集的点读词表（含复习状态）。
 *
 * 播放授权时顺手带上，播放器不用再多开一个请求。
 * 取不到（表结构异常等）时返回空数组，绝不阻断播放。
 */
function episodePointWords(episodeId, contentId, profileId, familyId) {
  try {
    const rows = db
      .prepare(
        `SELECT * FROM words
         WHERE family_id = ? AND status = 'active'
           AND (episode_id = ? OR (content_id = ? AND episode_id IS NULL))
         ORDER BY at_sec, created_at`,
      )
      .all(familyId, episodeId, contentId);
    if (!rows.length) return [];

    const ids = rows.map((r) => r.id);
    const placeholders = ids.map(() => '?').join(',');
    const progressMap = new Map();
    const favoriteSet = new Set();
    if (profileId) {
      for (const p of db
        .prepare(
          `SELECT word_id, seen_count, correct_count, review_stage, mastered
           FROM word_progress WHERE profile_id = ? AND word_id IN (${placeholders})`,
        )
        .all(profileId, ...ids)) {
        progressMap.set(p.word_id, p);
      }
      for (const f of db
        .prepare(
          `SELECT word_id FROM word_favorites WHERE profile_id = ? AND word_id IN (${placeholders})`,
        )
        .all(profileId, ...ids)) {
        favoriteSet.add(f.word_id);
      }
    }

    return rows.map((row) => {
      const p = progressMap.get(row.id);
      return {
        ...words.serializeWord(row, {
          seenCount: p?.seen_count || 0,
          correctCount: p?.correct_count || 0,
          reviewStage: p?.review_stage || 0,
          mastered: Boolean(p?.mastered),
          favorite: favoriteSet.has(row.id),
        }),
        atSec: Number(row.at_sec) || 0,
      };
    });
  } catch {
    return [];
  }
}

/*
 * 阶段 E3：内容点读联动。
 * 场景：孩子看动画时，画面上出现一个新词，想点一下看释义、听发音。
 * 词库里已经能用 `at_sec` 把单词挂到某一集的某个时间点，
 * 这里把它按时间排好返回，播放器根据当前播放位置把「该出现了」的词高亮。
 *
 * 参数：
 *   windowSec  只要某个时间窗内的词（默认 0 = 全部）。
 *              传 30 就只返回 [当前-30, 当前+30] 的词，减少传输。
 *   atSec      当前播放位置，配合 windowSec 用。
 *
 * 返回的每个词带 profile 视角的复习状态（是否已掌握/收藏），
 * 播放器可以据此决定要不要高亮提醒（已掌握的词不打扰）。
 */
router.get('/episodes/:episodeId/words', authRequired, (req, res) => {
  const episodeId = String(req.params.episodeId);
  const ep = db
    .prepare(
      `SELECT e.id, e.content_id, c.family_id FROM episodes e
       JOIN contents c ON c.id = e.content_id WHERE e.id = ?`,
    )
    .get(episodeId);
  if (!ep || ep.family_id !== req.auth.fid) return notFound(res, '没有找到这一集');

  const profileId = req.query.profileId ? String(req.query.profileId) : '';
  let profile = null;
  if (profileId) {
    profile = db
      .prepare('SELECT * FROM profiles WHERE id = ? AND family_id = ?')
      .get(profileId, req.auth.fid);
    if (!profile) return notFound(res, '没有找到这个孩子档案');
  }

  // 该集直接挂的单词 + 挂在该内容上的单词（at_sec = 0 的算「整部通用」）
  const rows = db
    .prepare(
      `SELECT * FROM words
       WHERE family_id = ? AND status = 'active'
         AND (episode_id = ? OR (content_id = ? AND episode_id IS NULL))
       ORDER BY at_sec, created_at`,
    )
    .all(req.auth.fid, episodeId, ep.content_id);

  const windowSec = Math.max(0, Number(req.query.windowSec) || 0);
  const atSec = Math.max(0, Number(req.query.atSec) || 0);

  const filtered = windowSec > 0
    ? rows.filter((r) => Math.abs(Number(r.at_sec) - atSec) <= windowSec)
    : rows;

  // 带上复习状态
  const progressMap = new Map();
  const favoriteSet = new Set();
  if (profile && filtered.length) {
    const ids = filtered.map((r) => r.id);
    const placeholders = ids.map(() => '?').join(',');
    const progresses = db
      .prepare(
        `SELECT word_id, seen_count, correct_count, review_stage, mastered
         FROM word_progress WHERE profile_id = ? AND word_id IN (${placeholders})`,
      )
      .all(profile.id, ...ids);
    for (const p of progresses) progressMap.set(p.word_id, p);
    const favs = db
      .prepare(
        `SELECT word_id FROM word_favorites WHERE profile_id = ? AND word_id IN (${placeholders})`,
      )
      .all(profile.id, ...ids);
    for (const f of favs) favoriteSet.add(f.word_id);
  }

  const items = filtered.map((row) => {
    const p = progressMap.get(row.id);
    return {
      ...words.serializeWord(row, {
        seenCount: p?.seen_count || 0,
        correctCount: p?.correct_count || 0,
        reviewStage: p?.review_stage || 0,
        mastered: Boolean(p?.mastered),
        favorite: favoriteSet.has(row.id),
      }),
      atSec: Number(row.at_sec) || 0,
    };
  });

  res.json({
    episodeId,
    contentId: ep.content_id,
    total: items.length,
    windowSec,
    atSec,
    items,
  });
});

/* -------------------------------------------------------------------------- */
/* 阶段 1.7：剧情配音                                                          */
/* -------------------------------------------------------------------------- */

/** 我的配音作品列表。 */
router.get('/profiles/:profileId/dubbing', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({ items: dubbing.listWorks(profile.id, req.query.limit) });
});

/**
 * 上传一段配音。
 * 字段：episodeId、startSec、endSec、title、audio（文件）
 */
router.post(
  '/dubbing',
  authRequired,
  audioUpload.single('audio'),
  wrap(async (req, res) => {
    const profile = profileOrFail(req, res);
    if (!profile) return;
    if (!req.file || !req.file.buffer?.length) return invalid(res, '没有收到录音文件');

    const episodeId = cleanText(req.body?.episodeId, 64);
    if (!episodeId) return invalid(res, '缺少 episodeId');

    const ep = db
      .prepare(
        `SELECT e.id, e.duration_sec, c.family_id FROM episodes e
         JOIN contents c ON c.id = e.content_id WHERE e.id = ?`,
      )
      .get(episodeId);
    if (!ep || ep.family_id !== req.auth.fid) return notFound(res, '没有找到这一集');

    const check = dubbing.validateClip(req.body?.startSec, req.body?.endSec, ep.duration_sec);
    if (check.error === 'INVALID_RANGE') return invalid(res, '结束时间要大于开始时间');
    if (check.error === 'TOO_SHORT') return invalid(res, `片段至少 ${dubbing.MIN_CLIP_SEC} 秒`);
    if (check.error === 'TOO_LONG') return invalid(res, `片段最多 ${dubbing.MAX_CLIP_SEC} 秒`);
    if (check.error === 'OUT_OF_RANGE') return invalid(res, '开始时间超过了片长');

    const ext = path.extname(req.file.originalname || '').replace('.', '') || 'webm';
    const work = dubbing.saveWork(profile.id, episodeId, {
      title: req.body?.title,
      startSec: check.startSec,
      endSec: check.endSec,
      buffer: req.file.buffer,
      ext,
    });

    audit(req, 'dubbing_create', { profileId: profile.id, workId: work.id });
    res.status(201).json(work);
  }),
);

/** 播放配音录音（需登录，且只能听自己的）。 */
router.get('/dubbing/:workId/audio', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const filePath = dubbing.workAudioPath(req.params.workId, profile.id);
  if (!filePath) return notFound(res, '没有找到这段配音');
  res.sendFile(path.resolve(filePath));
});

/** 删除一个配音作品。 */
router.delete('/dubbing/:workId', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const ok = dubbing.deleteWork(req.params.workId, profile.id);
  if (!ok) return notFound(res, '没有找到这段配音');
  audit(req, 'dubbing_delete', { profileId: profile.id, workId: req.params.workId });
  res.json({ deleted: true });
});

router.post('/admin/episodes/:episodeId/media', authRequired, parentRequired, (req, res) => {
  const ep = db.prepare('SELECT id FROM episodes WHERE id = ?').get(req.params.episodeId);
  if (!ep) return notFound(res, '没有找到这一集');
  if (!req.body?.mediaUrl && !req.body?.mediaPath) {
    return invalid(res, '需要提供 mediaUrl 或 mediaPath');
  }
  const created = mediaVariants.createMedia(req.params.episodeId, req.body || {});
  audit(req, 'media.create', { episodeId: req.params.episodeId, mediaId: created.id });
  res.status(201).json(created);
});

router.patch('/admin/media/:mediaId', authRequired, parentRequired, (req, res) => {
  const updated = mediaVariants.updateMedia(req.params.mediaId, req.body || {});
  if (!updated) return notFound(res, '没有找到这条媒体');
  audit(req, 'media.update', { mediaId: req.params.mediaId });
  res.json(updated);
});

router.delete('/admin/media/:mediaId', authRequired, parentRequired, (req, res) => {
  const ok = mediaVariants.deleteMedia(req.params.mediaId);
  if (!ok) return notFound(res, '没有找到这条媒体');
  audit(req, 'media.archive', { mediaId: req.params.mediaId });
  res.json({ archived: true });
});

/* ---- 阶段 2：课包 ---- */

router.get('/admin/contents/:contentId/courses', authRequired, parentRequired, (req, res) => {
  res.json({ items: courseSvc.listCourses(req.params.contentId) });
});

router.get('/admin/courses/:courseId', authRequired, parentRequired, (req, res) => {
  const c = courseSvc.getCourse(req.params.courseId);
  if (!c) return notFound(res, '没有找到这个课包');
  res.json(c);
});

router.post('/admin/contents/:contentId/courses', authRequired, parentRequired, (req, res) => {
  const content = db
    .prepare('SELECT id FROM contents WHERE id = ? AND family_id = ?')
    .get(req.params.contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');
  const created = courseSvc.createCourse(content.id, req.body || {});
  audit(req, 'course.create', { courseId: created.id });
  res.status(201).json(created);
});

router.patch('/admin/courses/:courseId', authRequired, parentRequired, (req, res) => {
  const updated = courseSvc.updateCourse(req.params.courseId, req.body || {});
  if (!updated) return notFound(res, '没有找到这个课包');
  audit(req, 'course.update', { courseId: req.params.courseId });
  res.json(updated);
});

router.delete('/admin/courses/:courseId', authRequired, parentRequired, (req, res) => {
  const ok = courseSvc.archiveCourse(req.params.courseId);
  if (!ok) return notFound(res, '没有找到这个课包');
  audit(req, 'course.archive', { courseId: req.params.courseId });
  res.json({ archived: true });
});

router.post('/admin/courses/:courseId/steps', authRequired, parentRequired, (req, res) => {
  const result = courseSvc.addStep(req.params.courseId, req.body || {});
  if (result.error === 'COURSE_NOT_FOUND') return notFound(res, '没有找到这个课包');
  if (result.error === 'EPISODE_NOT_FOUND') return notFound(res, '没有找到这一集');
  audit(req, 'course.add_step', { courseId: req.params.courseId, stepId: result.id });
  res.status(201).json(result);
});

router.patch('/admin/steps/:stepId', authRequired, parentRequired, (req, res) => {
  const updated = courseSvc.updateStep(req.params.stepId, req.body || {});
  if (!updated) return notFound(res, '没有找到这个步骤');
  audit(req, 'course.update_step', { stepId: req.params.stepId });
  res.json(courseSvc.serializeStep(updated));
});

router.delete('/admin/steps/:stepId', authRequired, parentRequired, (req, res) => {
  const ok = courseSvc.deleteStep(req.params.stepId);
  if (!ok) return notFound(res, '没有找到这个步骤');
  audit(req, 'course.delete_step', { stepId: req.params.stepId });
  res.json({ deleted: true });
});

router.get('/courses/:courseId', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const c = courseSvc.courseForProfile(req.params.courseId, profile.id);
  if (!c) return notFound(res, '没有找到这个课包');
  res.json(c);
});

router.post('/courses/:courseId/steps/:stepNo/complete', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const result = courseSvc.completeStep(
    req.params.courseId,
    profile.id,
    req.params.stepNo,
    req.body?.score,
  );
  if (result.error === 'STEP_LOCKED') return invalid(res, '这一步还没解锁');
  if (result.error === 'INVALID_STEP') return invalid(res, '无效的步骤编号');
  if (result.error === 'NO_STEPS') return invalid(res, '这个课包还没有步骤');
  if (result.error === 'COURSE_NOT_FOUND') return notFound(res, '没有找到这个课包');
  audit(req, 'course.complete_step', { courseId: req.params.courseId, stepNo: result.stepNo });
  // 阶段 3：完成课包步骤得经验
  try {
    growth.addExp(profile.id, 15, 'course_step', `${req.params.courseId}_${result.stepNo}`);
  } catch {
    /* 经验失败不影响主流程 */
  }
  res.json(result);
});

/* 阶段 3：成长小屋 */

router.get('/profiles/:profileId/house', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(growth.houseOverview(profile));
});

router.get('/profiles/:profileId/badges', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({ items: growth.listBadges(profile.id, profile.family_id) });
});

router.post('/profiles/:profileId/badges/check', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const stats = {
    totalTasksDone: db
      .prepare(
        `SELECT COUNT(*) AS n FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
         WHERE p.profile_id = ? AND t.status = 'completed'`,
      )
      .get(profile.id).n,
    streak: learning.streakFor(profile.id),
    masteredWords: db
      .prepare('SELECT COUNT(*) AS n FROM word_progress WHERE profile_id = ? AND mastered = 1')
      .get(profile.id).n,
    recordings: db.prepare('SELECT COUNT(*) AS n FROM recordings WHERE profile_id = ?').get(profile.id).n,
  };
  const awarded = growth.checkAutoBadges(profile, stats);
  res.json({ awarded, stats });
});

router.get('/admin/badges', authRequired, parentRequired, (req, res) => {
  const rows = db.prepare('SELECT * FROM badges WHERE family_id = ? ORDER BY sort').all(req.auth.fid);
  res.json({ items: rows.map((r) => growth.serializeBadge(r)) });
});

/* 阶段 3：扭蛋 + 装饰 */

router.get('/profiles/:profileId/decorations', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json({
    items: decorations.listDecorations(profile.id, profile.family_id),
    equipped: decorations.equippedDecoration(profile.id),
    recent: decorations.recentPulls(profile.id, 10),
  });
});

/* ---- 单词游戏（P0）---- */

// 一局答完结算成长币。按正确率给币，同一天同一档只发一次（addCoins 内部去重）。
/* ---- 听听推荐（P2）---- */

// 按「完播率 + 遗忘曲线 + 级别接近度」打分，而不是只按级别取第一条。
router.get('/profiles/:profileId/recommend/audio', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const limit = asInt(req.query.limit, 1, 20, 5);
  const exclude = req.query.exclude ? String(req.query.exclude) : null;
  res.json({ items: recommend.recommendAudio(profile, limit, exclude) });
});

router.post('/profiles/:profileId/word-game/reward', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const correct = asInt(req.body?.correct, 0, 999, 0);
  const total = asInt(req.body?.total, 1, 999, 8);
  if (correct > total) return invalid(res, '答对的题数不能超过总题数');
  const result = growth.grantGameCoins(profile.id, correct, total);
  res.json(result);
});

router.post('/profiles/:profileId/gacha/pull', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const result = decorations.pullGacha(profile.id, profile.family_id);
  if (result.error === 'NOT_ENOUGH_COINS') {
    return res.status(400).json({
      error: 'NOT_ENOUGH_COINS',
      message: `成长币不够啦，还差 ${result.need - result.have} 个`,
      need: result.need,
      have: result.have,
    });
  }
  if (result.error === 'POOL_EMPTY') return invalid(res, '还没有可抽取的装饰');
  if (result.error === 'HOUSE_MISSING') return notFound(res, '没有找到成长小屋');
  audit(req, 'gacha.pull', { profileId: profile.id, decorationId: result.decoration?.id });
  res.json(result);
});

router.put('/profiles/:profileId/decorations/equip', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const code = req.body?.code ? String(req.body.code) : '';
  const result = decorations.equipDecoration(profile.id, code);
  if (result.error === 'NOT_OWNED') return invalid(res, '还没有这个装饰');
  audit(req, 'decoration.equip', { profileId: profile.id, code });
  res.json(result);
});

router.get('/admin/decorations', authRequired, parentRequired, (req, res) => {
  const rows = db
    .prepare('SELECT * FROM decorations WHERE family_id = ? ORDER BY sort')
    .all(req.auth.fid);
  res.json({ items: rows.map((r) => decorations.serializeDecoration(r)) });
});

router.post('/admin/decorations', authRequired, parentRequired, (req, res) => {
  const name = String(req.body?.name || '').trim();
  if (!name) return invalid(res, '装饰名称不能为空');
  const created = decorations.createDecoration(req.auth.fid, req.body || {});
  audit(req, 'decoration.create', { decorationId: created.id });
  res.status(201).json(decorations.serializeDecoration(created));
});

router.post('/admin/badges', authRequired, parentRequired, (req, res) => {
  const title = String(req.body?.title || '').trim();
  if (!title) return invalid(res, '徽章名称不能为空');
  const created = growth.createBadge(req.auth.fid, req.body || {});
  audit(req, 'badge.create', { badgeId: created.id });
  res.status(201).json(growth.serializeBadge(created));
});

/* 阶段 3：启蒙报告 */

router.get('/profiles/:profileId/report/learning', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(enrichReport.learningSummary(profile));
});

router.get('/profiles/:profileId/report/learning/trend', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const days = Math.min(Math.max(Number(req.query.days) || 7, 1), 90);
  res.json(enrichReport.enrichmentTrend(profile.id, validDate(req.query.endDate), days));
});

router.get('/profiles/:profileId/report/learning/daily', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  res.json(enrichReport.enrichmentForDate(profile.id, validDate(req.query.date)));
});

router.get('/profiles/:profileId/favorites', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const rows = db
    .prepare(
      `SELECT c.*, l.external_code AS level_code, l.stage,
        (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status = 'active') AS episode_count,
        COALESCE(cp.view_count, 0) AS view_count, 1 AS favorite
       FROM favorites f JOIN contents c ON c.id = f.content_id
       JOIN levels l ON l.id = c.level_id
       LEFT JOIN content_progress cp ON cp.content_id = c.id AND cp.profile_id = ?
       WHERE f.profile_id = ? AND c.status = 'active' ORDER BY f.created_at DESC`,
    )
    .all(profile.id, profile.id);
  res.json({ items: rows.map((r) => contentSummary(r, profile.id)) });
});

router.post('/profiles/:profileId/favorites', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const contentId = cleanText(req.body.contentId, 64);
  const content = db
    .prepare("SELECT id FROM contents WHERE id = ? AND family_id = ? AND status = 'active'")
    .get(contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');
  db.prepare('INSERT OR IGNORE INTO favorites (profile_id, content_id, created_at) VALUES (?, ?, ?)').run(
    profile.id,
    contentId,
    nowIso(),
  );
  res.status(201).json({ ok: true, favorite: true });
});

router.delete('/profiles/:profileId/favorites/:contentId', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  db.prepare('DELETE FROM favorites WHERE profile_id = ? AND content_id = ?').run(profile.id, req.params.contentId);
  res.json({ ok: true, favorite: false });
});

router.get('/profiles/:profileId/history', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const limit = asInt(req.query.limit, 1, 100, 40);
  const rows = db
    .prepare(
      `SELECT h.position_sec, h.updated_at, e.id AS episode_id, e.title AS episode_title,
              e.duration_sec, e.cover_url, c.id AS content_id, c.title AS content_title,
              c.type, c.level_id, l.external_code AS level_code
       FROM history h JOIN episodes e ON e.id = h.episode_id JOIN contents c ON c.id = e.content_id
       JOIN levels l ON l.id = c.level_id
       WHERE h.profile_id = ? AND e.status = 'active' AND c.status = 'active'
       ORDER BY h.updated_at DESC LIMIT ?`,
    )
    .all(profile.id, limit);
  res.json({
    items: rows.map((r) => ({
      episodeId: r.episode_id,
      episodeTitle: r.episode_title,
      contentId: r.content_id,
      contentTitle: r.content_title,
      mediaType: r.type,
      levelId: r.level_id,
      levelCode: r.level_code,
      coverUrl: r.cover_url,
      durationSec: r.duration_sec,
      positionSec: r.position_sec,
      updatedAt: r.updated_at,
    })),
  });
});

router.delete('/profiles/:profileId/history', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  db.prepare('DELETE FROM history WHERE profile_id = ?').run(profile.id);
  res.json({ ok: true });
});

// B5：单条删除。孩子端「最近播放」长按删除用。
router.delete('/profiles/:profileId/history/:episodeId', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const result = db
    .prepare('DELETE FROM history WHERE profile_id = ? AND episode_id = ?')
    .run(profile.id, req.params.episodeId);
  res.json({ ok: true, deleted: result.changes || 0 });
});

/* ------------------------------------------------------------------ */
/* Daily plans / reports                                               */
/* ------------------------------------------------------------------ */

router.get('/profiles/:profileId/plan', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const date = validDate(req.query.date);
  if (date > logicalDate()) return invalid(res, '不能查看未来日期的计划');
  const plan = planForDate(profile, date);
  res.json({ plan, quota: learning.quotaSnapshot(profile.id, logicalDate()) });
});

router.post('/profiles/:profileId/plan/regenerate', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const today = logicalDate();
  const plan = db
    .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
    .get(profile.id, today);
  if (plan?.status === 'completed') {
    return res.status(409).json({ error: 'PLAN_ALREADY_COMPLETED', message: '今天的计划已经完成，不需要重新生成' });
  }
  const regenerated = db
    .prepare("SELECT COUNT(*) AS n FROM audit_log WHERE family_id = ? AND action = 'plan_regenerate' AND detail LIKE ?")
    .get(req.auth.fid, `%${profile.id}%${today}%`).n;
  if (regenerated >= 2) {
    return res.status(429).json({ error: 'REGENERATE_LIMIT', message: '今天重新生成计划的次数已用完' });
  }
  if (plan) {
    db.prepare('DELETE FROM daily_tasks WHERE plan_id = ?').run(plan.id);
    db.prepare('DELETE FROM daily_plans WHERE id = ?').run(plan.id);
  }
  const next = learning.getPlan(profile, today);
  audit(req, 'plan_regenerate', { profileId: profile.id, date: today, planId: next?.id });
  res.json({ plan: next, quota: learning.quotaSnapshot(profile.id) });
});

router.post('/tasks/:taskId/complete', authRequired, parentRequired, async (req, res) => {
  const task = taskWithFamily(req.params.taskId, req.auth.fid);
  if (!task) return notFound(res, '没有找到这个任务');
  const updated = learning.markTaskCompleted(task.id, 'parent');
  audit(req, 'task_complete', { taskId: task.id, profileId: task.profile_id });
  // 修复：任务完成立即检查徽章，让解锁弹窗能在当前页面就弹出来，
  // 不需要孩子另外跑一趟「成长小屋」。
  const newBadges = await learning.resolveNewBadges(task.profile_id);
  res.json({
    task: updated,
    plan: learning.serializePlan(db.prepare('SELECT * FROM daily_plans WHERE id = ?').get(task.plan_id)),
    newBadges,
  });
});

router.post('/tasks/:taskId/swap', authRequired, (req, res) => {
  const task = taskWithFamily(req.params.taskId, req.auth.fid);
  if (!task) return notFound(res, '没有找到这个任务');
  const profile = learning.getProfile(task.profile_id, req.auth.fid);
  if (!profile) return notFound(res, '没有找到这个孩子档案');
  const result = learning.swapTask(task.id, profile);
  if (result.error === 'ONLY_TODAY') return invalid(res, '只能更换今天的任务');
  if (result.error === 'ALREADY_COMPLETED') return invalid(res, '任务已经完成');
  if (result.error === 'SWAP_LIMIT') return res.status(429).json({ error: 'SWAP_LIMIT', message: '每个任务最多更换 3 次' });
  if (result.error === 'NO_ALTERNATIVE') return notFound(res, '暂时没有可替换的内容');
  res.json(result);
});

router.get('/profiles/:profileId/report/daily', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const date = validDate(req.query.date);
  if (date > logicalDate()) return invalid(res, '不能查看未来日期');
  res.json(learning.dailyReport(profile, date));
});

router.get('/profiles/:profileId/report/weekly', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const endDate = validDate(req.query.date);
  if (endDate > logicalDate()) return invalid(res, '不能查看未来日期');
  res.json(learning.weeklyReport(profile, endDate));
});

router.get('/profiles/:profileId/report/monthly', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const month = /^\d{4}-\d{2}$/.test(String(req.query.month || '')) ? String(req.query.month) : logicalDate().slice(0, 7);
  res.json(learning.monthlyReport(profile, month));
});

/* ------------------------------------------------------------------ */
/* Quotas                                                              */
/* ------------------------------------------------------------------ */

router.get('/profiles/:profileId/quota', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const date = validDate(req.query.date);
  res.json(learning.quotaSnapshot(profile.id, date));
});

router.put('/profiles/:profileId/quota', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const body = req.body || {};
  for (const mediaType of ['video', 'audio']) {
    const incoming = body[mediaType];
    if (!incoming) continue;
    const current = learning.getRule(profile.id, mediaType);
    const dailyMin = incoming.dailyMin !== undefined ? asInt(incoming.dailyMin, 0, 240, 30) : Math.round(current.daily_sec / 60);
    const sessionMin = incoming.sessionMin !== undefined ? asInt(incoming.sessionMin, 0, 120, 15) : Math.round(current.session_sec / 60);
    const quietStart = incoming.quietStart !== undefined ? parseClockOrNull(incoming.quietStart) : current.quiet_start;
    const quietEnd = incoming.quietEnd !== undefined ? parseClockOrNull(incoming.quietEnd) : current.quiet_end;
    const weekStart = incoming.weekdayQuietStart !== undefined ? parseClockOrNull(incoming.weekdayQuietStart) : current.weekday_quiet_start;
    const weekEnd = incoming.weekdayQuietEnd !== undefined ? parseClockOrNull(incoming.weekdayQuietEnd) : current.weekday_quiet_end;
    const endStart = incoming.weekendQuietStart !== undefined ? parseClockOrNull(incoming.weekendQuietStart) : current.weekend_quiet_start;
    const endEnd = incoming.weekendQuietEnd !== undefined ? parseClockOrNull(incoming.weekendQuietEnd) : current.weekend_quiet_end;
    const lockMode = ['hard', 'finish_episode'].includes(incoming.lockMode)
      ? incoming.lockMode
      : current.lock_mode || 'hard';
    const requireTasks = incoming.requireTasksFirst !== undefined ? (incoming.requireTasksFirst ? 1 : 0) : current.require_tasks_first;
    const freePlay = incoming.freePlayEnabled !== undefined ? (incoming.freePlayEnabled ? 1 : 0) : current.free_play_enabled;
    db.prepare(
      `UPDATE quota_rules SET daily_sec = ?, session_sec = ?, quiet_start = ?, quiet_end = ?,
        weekday_quiet_start = ?, weekday_quiet_end = ?, weekend_quiet_start = ?, weekend_quiet_end = ?,
        lock_mode = ?, require_tasks_first = ?, free_play_enabled = ? WHERE id = ?`,
    ).run(
      dailyMin * 60, sessionMin * 60, quietStart, quietEnd,
      weekStart, weekEnd, endStart, endEnd,
      lockMode, requireTasks, freePlay, current.id,
    );
  }
  audit(req, 'quota_update', { profileId: profile.id, body });
  res.json(learning.quotaSnapshot(profile.id));
});

function parseClockOrNull(value) {
  if (value === null || value === '') return null;
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(value));
  if (!m) return null;
  const h = Number(m[1]);
  const min = Number(m[2]);
  if (h > 23 || min > 59) return null;
  return `${String(h).padStart(2, '0')}:${String(min).padStart(2, '0')}`;
}

router.post('/profiles/:profileId/quota/bonus', authRequired, parentRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const mediaType = req.body.mediaType === 'audio' ? 'audio' : 'video';
  const minutes = asInt(req.body.minutes, 1, 120, 10);
  const quota = learning.quotaOverride(profile.id, mediaType, minutes, cleanText(req.body.reason, 80), req.auth.uid);
  audit(req, 'quota_bonus', { profileId: profile.id, mediaType, minutes });
  res.json({ quota });
});

router.post('/parent/unlock', authRequired, parentRequired, (req, res) => {
  const sessionId = cleanText(req.body.sessionId, 64);
  let session = sessionId
    ? db
        .prepare(
          `SELECT s.*, pr.family_id, pr.id AS profile_id FROM play_sessions s
           JOIN profiles pr ON pr.id = s.profile_id WHERE s.id = ? AND pr.family_id = ?`,
        )
        .get(sessionId, req.auth.fid)
    : null;
  const profileId = req.body.profileId || session?.profile_id;
  if (!profileId) return invalid(res, '缺少 profileId');
  const profile = learning.getProfile(profileId, req.auth.fid);
  if (!profile) return notFound(res, '没有找到这个孩子档案');
  const mediaType = req.body.mediaType === 'audio' ? 'audio' : session?.media_type || 'video';
  const minutes = asInt(req.body.minutes, 1, 60, 15);
  let resumed = null;
  if (session) {
    const result = learning.resumeSession(session.id, profile, minutes);
    if (result?.error === 'QUIET_HOURS') {
      return res.status(403).json({ error: 'QUIET_HOURS', message: '休息时段不能解锁，请先在家长中心调整休息时段' });
    }
    resumed = result?.session || null;
  }
  const quota = learning.quotaOverride(profile.id, mediaType, minutes, cleanText(req.body.reason, 80) || '家长解锁', req.auth.uid);
  audit(req, 'parent_unlock', { profileId: profile.id, sessionId, mediaType, minutes });
  res.json({ quota, session: resumed });
});

/* ------------------------------------------------------------------ */
/* Playback                                                            */
/* ------------------------------------------------------------------ */

router.post('/play/authorize', authRequired, (req, res) => {
  const profile = profileOrFail(req, res);
  if (!profile) return;
  const episodeId = cleanText(req.body.episodeId, 80);
  const taskId = req.body.taskId ? cleanText(req.body.taskId, 80) : null;
  if (!episodeId) return invalid(res, '缺少 episodeId');
  if (taskId) {
    const task = taskWithFamily(taskId, req.auth.fid);
    if (!task || task.profile_id !== profile.id) return notFound(res, '没有找到这个任务');
    if (task.episode_id !== episodeId) return invalid(res, '任务与播放内容不一致');
    if (task.plan_date !== logicalDate()) return invalid(res, '这条任务不在今天');
  }
  const check = learning.checkPlayback(profile, episodeId, taskId, req.body.mediaType);
  if (check.error) {
    return res.status(check.status || 403).json({
      error: check.error,
      message: check.message,
      quota: check.quota,
      openTasks: check.openTasks,
    });
  }
  // 阶段 5 · D8：并发播放上限。同一设备重开不算超限。
  const concurrent = learning.checkConcurrent(profile.id, req.auth.fid, req.body.deviceId);
  if (!concurrent.allowed) {
    return res.status(409).json({
      error: 'TOO_MANY_CONCURRENT',
      message: `已经有 ${concurrent.activeCount} 个设备在放了，先暂停一个再开新的吧`,
      limit: concurrent.limit,
      activeCount: concurrent.activeCount,
      sessions: concurrent.sessions,
    });
  }
  const session = learning.createSession(profile, episodeId, taskId, req.body.deviceId);
  const { token } = signMediaAccess({
    sessionId: session.id,
    episodeId,
    profileId: profile.id,
  });
  const ep = check.episode;
  let mediaUrl = null;
  if (ep.media_url) mediaUrl = ep.media_url;
  else if (config.storageMode === 'oss' && ossStatus().configured && ep.media_path) {
    mediaUrl = signedGetUrl(ep.media_path, 60 * 60 * 4);
  }
  if (!mediaUrl) {
    mediaUrl = `/api/media/${encodeURIComponent(session.id)}/${encodeURIComponent(episodeId)}?t=${encodeURIComponent(token)}`;
  }
  const progress = db
    .prepare('SELECT position_sec, completed FROM watch_progress WHERE profile_id = ? AND episode_id = ?')
    .get(profile.id, episodeId);
  res.json({
    sessionId: session.id,
    mediaUrl,
    mediaType: check.mediaType,
    expiresInSec: 4 * 60 * 60,
    episode: {
      id: ep.id,
      title: ep.title,
      contentId: ep.content_id,
      contentTitle: ep.content_title,
      coverUrl: ep.cover_url || ep.content_cover,
      durationSec: ep.duration_sec,
      levelId: ep.level_id,
      contentRole: ep.content_role,
      subtitleUrl: ep.subtitle_url || '',
      subtitles: subtitleTracksFor(ep.id, ep.subtitle_url),
      introEndSec: ep.intro_end_sec || 0,
      outroStartSec: ep.outro_start_sec || 0,
      // 阶段 E3：点读词表（只看该集挂的词）
      pointWords: episodePointWords(ep.id, ep.content_id, profile.id, req.auth.fid),
    },
    quota: check.quota,
    task: check.task ? learning.serializeTask(check.task) : null,
    resumePositionSec: progress?.position_sec || 0,
    // 「播完本集再锁」：额度已满但仍允许开最后一集
    softLock: check.softLock === true,
    lockAfterEpisode: check.lockAfterEpisode === true,
    message: check.message || null,
  });
});

router.post('/play/:sessionId/heartbeat', authRequired, async (req, res) => {
  const session = db
    .prepare(
      `SELECT s.*, pr.family_id FROM play_sessions s JOIN profiles pr ON pr.id = s.profile_id
       WHERE s.id = ? AND pr.family_id = ?`,
    )
    .get(req.params.sessionId, req.auth.fid);
  if (!session) return notFound(res, '播放会话不存在');
  const profile = learning.getProfile(session.profile_id, req.auth.fid);
  if (!profile) return notFound(res, '没有找到这个孩子档案');
  const result = learning.heartbeat(session.id, profile, req.body);
  if (result.error === 'SESSION_NOT_FOUND') return notFound(res, '播放会话不存在');
  if (result.error === 'CONTENT_UNAVAILABLE') {
    return res.status(410).json({ error: result.error, message: '内容已下架' });
  }
  // 修复：心跳会自动把任务标为完成（孩子看够阈值就完成），
  // 徽章检查必须挂在这里，否则孩子完成任务永远看不到解锁弹窗。
  let newBadges = [];
  if (result.task && result.task.status === 'completed') {
    newBadges = await learning.resolveNewBadges(profile.id);
  }
  res.json(newBadges.length > 0 ? { ...result, newBadges } : result);
});

router.post('/play/:sessionId/end', authRequired, (req, res) => {
  const session = db
    .prepare(
      `SELECT s.*, pr.family_id FROM play_sessions s JOIN profiles pr ON pr.id = s.profile_id
       WHERE s.id = ? AND pr.family_id = ?`,
    )
    .get(req.params.sessionId, req.auth.fid);
  if (!session) return notFound(res, '播放会话不存在');
  const profile = learning.getProfile(session.profile_id, req.auth.fid);
  if (!profile) return notFound(res, '没有找到这个孩子档案');
  const result = learning.endSession(session.id, profile, req.body);
  res.json({ session: result, quota: learning.quotaFor(profile.id, session.media_type) });
});

router.get('/media/:sessionId/:episodeId', (req, res) => {
  const session = db.prepare('SELECT * FROM play_sessions WHERE id = ?').get(req.params.sessionId);
  if (!session || session.episode_id !== req.params.episodeId) {
    return res.status(403).json({ error: 'MEDIA_FORBIDDEN' });
  }
  if (!verifySessionMedia(req.query.t, session.id, session.episode_id, session.profile_id)) {
    return res.status(403).json({ error: 'MEDIA_FORBIDDEN', message: '媒体链接无效或已过期' });
  }
  const ep = db.prepare('SELECT * FROM episodes WHERE id = ?').get(session.episode_id);
  if (!ep || ep.status !== 'active') return res.status(404).json({ error: 'MEDIA_NOT_FOUND' });
  if (ep.media_url) return res.redirect(302, ep.media_url);
  const filePath = safeMediaPath(ep.media_path);
  if (!filePath) return res.status(404).json({ error: 'MEDIA_NOT_FOUND' });
  streamMedia(req, res, filePath);
});

/* ------------------------------------------------------------------ */
/* Parent overview                                                     */
/* ------------------------------------------------------------------ */

router.get('/parent/overview', authRequired, parentRequired, (req, res) => {
  const profiles = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(req.auth.fid);
  const items = profiles.map((profile) => {
    const quota = learning.quotaSnapshot(profile.id);
    const plan = learning.getPlan(profile, logicalDate());
    const week = learning.weeklyReport(profile);
    const last = db
      .prepare(
        `SELECT s.*, e.title AS episode_title, c.title AS content_title
         FROM play_sessions s JOIN episodes e ON e.id = s.episode_id JOIN contents c ON c.id = e.content_id
         WHERE s.profile_id = ? ORDER BY s.started_at DESC LIMIT 1`,
      )
      .get(profile.id);
    return {
      profile: learning.publicProfile(profile),
      quota,
      plan: {
        id: plan.id,
        status: plan.status,
        requiredDone: plan.requiredDone,
        requiredCount: plan.requiredCount,
        progressPct: plan.progressPct,
        tasks: plan.tasks.map((t) => ({
          id: t.id,
          title: t.title,
          mediaType: t.mediaType,
          required: t.required,
          status: t.status,
          progressPct: t.progressPct,
        })),
      },
      week: {
        videoMin: week.totals.videoMin,
        audioMin: week.totals.audioMin,
        completionPct: week.totals.completionPct,
        streak: week.streak,
      },
      lastActivity: last
        ? {
            sessionId: last.id,
            contentTitle: last.content_title,
            episodeTitle: last.episode_title,
            mediaType: last.media_type,
            effectiveSec: last.effective_sec,
            startedAt: last.started_at,
            status: last.status,
          }
        : null,
    };
  });
  const contentStats = db
    .prepare(
      `SELECT
         (SELECT COUNT(*) FROM contents WHERE family_id = ? AND status = 'active') AS contents,
         (SELECT COUNT(*) FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? AND e.status = 'active') AS episodes,
         (SELECT COUNT(*) FROM contents WHERE family_id = ? AND status = 'active' AND NOT EXISTS
            (SELECT 1 FROM episodes e WHERE e.content_id = contents.id AND e.status = 'active')) AS emptyContents`,
    )
    .get(req.auth.fid, req.auth.fid, req.auth.fid);
  const recentSessions = db
    .prepare(
      `SELECT s.id, s.started_at, s.effective_sec, s.status, s.media_type,
              pr.name AS profile_name, pr.avatar, c.title AS content_title, e.title AS episode_title
       FROM play_sessions s JOIN profiles pr ON pr.id = s.profile_id
       JOIN episodes e ON e.id = s.episode_id JOIN contents c ON c.id = e.content_id
       WHERE pr.family_id = ? ORDER BY s.started_at DESC LIMIT 12`,
    )
    .all(req.auth.fid);
  const alerts = [];
  for (const item of items) {
    if (item.quota.video.remainingSec === 0) alerts.push(`${item.profile.name} 今天的视频时间已用完`);
    if (item.plan.requiredCount > 0 && item.plan.requiredDone === 0) {
      alerts.push(`${item.profile.name} 今天还没有开始计划`);
    }
  }
  if (contentStats.emptyContents > 0) alerts.push(`${contentStats.emptyContents} 个内容还没有上传节目`);
  if (profiles.length > 0 && learning.quotaFor(profiles[0].id, 'video').quietNow) {
    alerts.push('当前处于休息时段');
  }
  res.json({
    items,
    contentStats,
    recentSessions,
    alerts,
    storage: ossStatus(),
    familySettings: settingsMap(req.auth.fid),
  });
});

router.get('/parent/sessions', authRequired, parentRequired, (req, res) => {
  const date = validDate(req.query.date);
  const profileId = req.query.profileId ? String(req.query.profileId) : null;
  const where = ['s.usage_date = ?', 'pr.family_id = ?'];
  const params = [date, req.auth.fid];
  if (profileId) {
    where.push('s.profile_id = ?');
    params.push(profileId);
  }
  const rows = db
    .prepare(
      `SELECT s.*, pr.name AS profile_name, pr.avatar, e.title AS episode_title,
              e.duration_sec, c.title AS content_title, c.type
       FROM play_sessions s JOIN profiles pr ON pr.id = s.profile_id
       JOIN episodes e ON e.id = s.episode_id JOIN contents c ON c.id = e.content_id
       WHERE ${where.join(' AND ')} ORDER BY s.started_at DESC LIMIT 200`,
    )
    .all(...params);
  res.json({
    date,
    items: rows.map((r) => ({
      id: r.id,
      profileName: r.profile_name,
      avatar: r.avatar,
      contentTitle: r.content_title,
      episodeTitle: r.episode_title,
      mediaType: r.type,
      durationSec: r.duration_sec,
      effectiveSec: r.effective_sec,
      status: r.status,
      lockReason: r.locked_reason,
      startedAt: r.started_at,
      endedAt: r.ended_at,
    })),
  });
});

/* ------------------------------------------------------------------ */
/* Family settings / devices / pairing                                 */
/* ------------------------------------------------------------------ */

router.get('/settings', authRequired, (req, res) => {
  res.json({ settings: settingsMap(req.auth.fid), storage: ossStatus() });
});

router.put('/settings', authRequired, parentRequired, (req, res) => {
  const incoming = req.body.settings || req.body;
  // 并发播放上限只接受 1-5，其他值直接拒掉，避免家长误填把全家锁死。
  if (incoming.max_concurrent_play !== undefined) {
    const n = Number(incoming.max_concurrent_play);
    if (!Number.isInteger(n) || n < 1 || n > 5) {
      return invalid(res, '同时播放上限只能是 1-5');
    }
  }
  const allowed = [
    'only_english',
    'default_mode',
    'tv_mode',
    'weekly_goal_min',
    'child_lock',
    'limit_level_browse',
    'max_devices',
    'daily_reminder',
    // 阶段 5 · D8：并发播放上限（1-5）
    'max_concurrent_play',
  ];
  for (const key of allowed) {
    if (incoming[key] === undefined) continue;
    db.prepare(
      `INSERT INTO settings (family_id, key, value) VALUES (?, ?, ?)
       ON CONFLICT(family_id, key) DO UPDATE SET value = excluded.value`,
    ).run(req.auth.fid, key, cleanText(incoming[key], 64));
  }
  audit(req, 'settings_update', { keys: Object.keys(incoming) });
  res.json({ settings: settingsMap(req.auth.fid) });
});

router.get('/export', authRequired, parentRequired, (req, res) => {
  const family = getFamily();
  if (!family || family.id !== req.auth.fid) return notFound(res, '家庭不存在');
  const familyId = family.id;
  const profiles = db.prepare('SELECT * FROM profiles WHERE family_id = ? ORDER BY created_at').all(familyId);
  const data = {
    exportedAt: nowIso(),
    app: config.appName,
    version: 1,
    family: serializeFamily(family),
    users: db
      .prepare('SELECT id, username, display_name, role, created_at FROM users WHERE family_id = ?')
      .all(familyId),
    settings: settingsMap(familyId),
    profiles: profiles.map((p) => ({
      ...learning.publicProfile(p),
      settings: learning.getProfileSettings(p.id),
    })),
    quotaRules: db
      .prepare(
        'SELECT q.* FROM quota_rules q JOIN profiles p ON p.id = q.profile_id WHERE p.family_id = ?',
      )
      .all(familyId),
    quotaUsage: db
      .prepare(
        'SELECT u.* FROM quota_usage u JOIN profiles p ON p.id = u.profile_id WHERE p.family_id = ?',
      )
      .all(familyId),
    quotaOverrides: db
      .prepare(
        'SELECT o.* FROM quota_overrides o JOIN profiles p ON p.id = o.profile_id WHERE p.family_id = ?',
      )
      .all(familyId),
    contents: db
      .prepare(
        `SELECT id, type, title, subtitle, description, cover_url, level_id, content_role, age_min, age_max,
                language, difficulty, category, tags, status, featured, created_at, updated_at
         FROM contents WHERE family_id = ? ORDER BY level_id, created_at`,
      )
      .all(familyId),
    episodes: db
      .prepare(
        `SELECT e.id, e.content_id, e.title, e.episode_no, e.duration_sec, e.media_url, e.cover_url,
                e.subtitle_url, e.intro_end_sec, e.outro_start_sec, e.sort, e.status, e.created_at
         FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? ORDER BY e.content_id, e.sort`,
      )
      .all(familyId),
    subtitles: db
      .prepare(
        `SELECT s.id, s.episode_id, s.lang, s.label, s.url, s.is_default, s.created_at
         FROM episode_subtitles s JOIN episodes e ON e.id = s.episode_id
         JOIN contents c ON c.id = e.content_id WHERE c.family_id = ?`,
      )
      .all(familyId),
    playlists: db
      .prepare('SELECT * FROM playlists WHERE family_id = ? ORDER BY created_at')
      .all(familyId),
    playlistItems: db
      .prepare(
        `SELECT i.* FROM playlist_items i JOIN playlists p ON p.id = i.playlist_id
         WHERE p.family_id = ? ORDER BY i.playlist_id, i.sort`,
      )
      .all(familyId),
    restrictions: db
      .prepare(
        `SELECT r.* FROM content_restrictions r JOIN profiles p ON p.id = r.profile_id WHERE p.family_id = ?`,
      )
      .all(familyId),
    plans: db
      .prepare(
        `SELECT p.* FROM daily_plans p JOIN profiles pr ON pr.id = p.profile_id WHERE pr.family_id = ? ORDER BY p.plan_date`,
      )
      .all(familyId),
    tasks: db
      .prepare(
        `SELECT t.* FROM daily_tasks t JOIN daily_plans p ON p.id = t.plan_id
         JOIN profiles pr ON pr.id = p.profile_id WHERE pr.family_id = ? ORDER BY p.plan_date, t.sort`,
      )
      .all(familyId),
    playSessions: db
      .prepare(
        `SELECT s.* FROM play_sessions s JOIN profiles p ON p.id = s.profile_id WHERE p.family_id = ? ORDER BY s.started_at`,
      )
      .all(familyId),
    watchProgress: db
      .prepare(
        `SELECT w.* FROM watch_progress w JOIN profiles p ON p.id = w.profile_id WHERE p.family_id = ?`,
      )
      .all(familyId),
    contentProgress: db
      .prepare(
        `SELECT c.* FROM content_progress c JOIN profiles p ON p.id = c.profile_id WHERE p.family_id = ?`,
      )
      .all(familyId),
    favorites: db
      .prepare(
        `SELECT f.* FROM favorites f JOIN profiles p ON p.id = f.profile_id WHERE p.family_id = ?`,
      )
      .all(familyId),
    stars: db
      .prepare(
        `SELECT s.* FROM star_ledger s JOIN profiles p ON p.id = s.profile_id WHERE p.family_id = ? ORDER BY s.created_at`,
      )
      .all(familyId),
  };
  audit(req, 'data_export', {});
  res.setHeader('Content-Disposition', `attachment; filename="sprout-export-${logicalDate()}.json"`);
  res.json(data);
});

router.get('/devices', authRequired, (req, res) => {
  const rows = db.prepare('SELECT * FROM devices WHERE family_id = ? ORDER BY last_seen DESC').all(req.auth.fid);
  res.json({
    items: rows.map((d) => ({
      id: d.id,
      name: d.name,
      platform: d.platform,
      lastSeen: d.last_seen,
      createdAt: d.created_at,
    })),
  });
});

router.delete('/devices/:deviceId', authRequired, parentRequired, (req, res) => {
  db.prepare('DELETE FROM devices WHERE id = ? AND family_id = ?').run(req.params.deviceId, req.auth.fid);
  res.json({ ok: true });
});

const pairingCodes = new Map();
function cleanupPairingCodes() {
  const now = Date.now();
  for (const [code, value] of pairingCodes) {
    if (value.expires < now) pairingCodes.delete(code);
  }
}

router.post('/pairing/code', authRequired, parentRequired, (req, res) => {
  cleanupPairingCodes();
  const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
  const expires = Date.now() + 10 * 60 * 1000;
  pairingCodes.set(code, { familyId: req.auth.fid, expires });
  res.json({ code, expiresAt: new Date(expires).toISOString(), expiresInSec: 600 });
});

router.post('/pairing/claim', (req, res) => {
  cleanupPairingCodes();
  const code = cleanText(req.body.code, 12).replace(/\s/g, '');
  const key = `pair:${req.ip}`;
  if (rateLimited(key, 12, 10 * 60 * 1000)) {
    return res.status(429).json({ error: 'TOO_MANY_ATTEMPTS', message: '尝试次数过多' });
  }
  const entry = pairingCodes.get(code);
  if (!entry || entry.expires < Date.now()) {
    return res.status(404).json({ error: 'PAIRING_CODE_INVALID', message: '配对码无效或已过期' });
  }
  const family = db.prepare('SELECT * FROM families WHERE id = ?').get(entry.familyId);
  const user = getPrimaryUser();
  if (!family || !user) return notFound(res, '家庭信息不存在');
  const maxDevices = Math.max(1, Math.min(20, Number(settingsMap(family.id).max_devices) || 4));
  const deviceCount = db.prepare('SELECT COUNT(*) AS n FROM devices WHERE family_id = ?').get(family.id).n;
  if (deviceCount >= maxDevices) {
    return res.status(409).json({
      error: 'DEVICE_LIMIT',
      message: `最多只能绑定 ${maxDevices} 台设备，请先在家长中心移除旧设备`,
    });
  }
  pairingCodes.delete(code);
  const deviceId = `dev_${crypto.randomUUID().replace(/-/g, '').slice(0, 12)}`;
  const now = nowIso();
  db.prepare('INSERT INTO devices (id, family_id, name, platform, last_seen, created_at) VALUES (?, ?, ?, ?, ?, ?)').run(
    deviceId,
    family.id,
    cleanText(req.body.deviceName, 64) || '家庭电视',
    cleanText(req.body.platform, 24) || 'web',
    now,
    now,
  );
  const token = issueToken({ ...user, role: 'device' }, family);
  const profiles = db
    .prepare('SELECT * FROM profiles WHERE family_id = ? AND archived = 0 ORDER BY created_at')
    .all(family.id)
    .map(learning.publicProfile);
  res.json({
    token,
    device: { id: deviceId, name: cleanText(req.body.deviceName, 64) || '家庭电视' },
    family: serializeFamily(family),
    profiles,
    settings: settingsMap(family.id),
  });
});

/* ------------------------------------------------------------------ */
/* Admin content & templates                                           */
/* ------------------------------------------------------------------ */

const uploadStorage = multer.diskStorage({
  destination(req, file, cb) {
    fs.mkdirSync(UPLOAD_DIR, { recursive: true });
    cb(null, UPLOAD_DIR);
  },
  filename(req, file, cb) {
    const ext = path.extname(file.originalname || '').toLowerCase();
    const safe = /^\.[a-z0-9]{1,8}$/.test(ext) ? ext : '';
    cb(null, `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${safe}`);
  },
});
const mediaUpload = multer({
  storage: uploadStorage,
  limits: { fileSize: 4 * 1024 * 1024 * 1024 },
  fileFilter(req, file, cb) {
    const ok =
      /^video\//.test(file.mimetype || '') ||
      /^audio\//.test(file.mimetype || '') ||
      /\.(mp4|m4v|webm|mov|mp3|m4a|aac|wav|ogg)$/i.test(file.originalname || '');
    cb(ok ? null : new Error('只支持视频或音频文件'), ok);
  },
});

const imageStorage = multer.diskStorage({
  destination(req, file, cb) {
    const dir = path.join(UPLOAD_DIR, 'images');
    fs.mkdirSync(dir, { recursive: true });
    cb(null, dir);
  },
  filename(req, file, cb) {
    const ext = path.extname(file.originalname || '').toLowerCase();
    const safe = /^\.[a-z0-9]{1,8}$/.test(ext) ? ext : '.png';
    cb(null, `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${safe}`);
  },
});
const imageUpload = multer({
  storage: imageStorage,
  limits: { fileSize: 12 * 1024 * 1024 },
  fileFilter(req, file, cb) {
    const ok = /^image\//.test(file.mimetype || '') || /\.(png|jpg|jpeg|webp|svg)$/i.test(file.originalname || '');
    cb(ok ? null : new Error('只支持图片文件'), ok);
  },
});

const subtitleStorage = multer.diskStorage({
  destination(req, file, cb) {
    const dir = path.join(UPLOAD_DIR, 'subtitles');
    fs.mkdirSync(dir, { recursive: true });
    cb(null, dir);
  },
  filename(req, file, cb) {
    const ext = path.extname(file.originalname || '').toLowerCase();
    const safe = ext === '.srt' ? '.srt' : '.vtt';
    cb(null, `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${safe}`);
  },
});
const subtitleUpload = multer({
  storage: subtitleStorage,
  limits: { fileSize: 2 * 1024 * 1024 },
  fileFilter(req, file, cb) {
    const ok =
      /\.(vtt|srt)$/i.test(file.originalname || '') ||
      /^text\/(vtt|plain)$/i.test(file.mimetype || '') ||
      /application\/x-subrip/i.test(file.mimetype || '');
    cb(ok ? null : new Error('只支持 VTT 或 SRT 字幕文件'), ok);
  },
});

router.get('/admin/overview', authRequired, parentRequired, (req, res) => {
  const stats = db
    .prepare(
      `SELECT
        (SELECT COUNT(*) FROM contents WHERE family_id = ?) AS allContents,
        (SELECT COUNT(*) FROM contents WHERE family_id = ? AND status = 'active') AS activeContents,
        (SELECT COUNT(*) FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ?) AS allEpisodes,
        (SELECT COUNT(*) FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? AND e.status = 'active') AS activeEpisodes,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ?) AS mediaSeconds,
        (SELECT COUNT(*) FROM profiles WHERE family_id = ? AND archived = 0) AS profiles`,
    )
    .get(req.auth.fid, req.auth.fid, req.auth.fid, req.auth.fid, req.auth.fid, req.auth.fid);
  res.json({
    stats: {
      ...stats,
      mediaHours: Math.round((stats.mediaSeconds / 3600) * 10) / 10,
    },
    storage: ossStatus(),
    levels: learning.getLevels(),
  });
});

router.get('/admin/contents', authRequired, parentRequired, (req, res) => {
  const q = cleanText(req.query.q, 64);
  const where = ['c.family_id = ?'];
  const params = [req.auth.fid];
  if (req.query.status && req.query.status !== 'all') {
    where.push('c.status = ?');
    params.push(String(req.query.status));
  }
  if (req.query.type) {
    where.push('c.type = ?');
    params.push(String(req.query.type));
  }
  if (q) {
    where.push('(c.title LIKE ? OR c.subtitle LIKE ?)');
    params.push(`%${q}%`, `%${q}%`);
  }
  const rows = db
    .prepare(
      `SELECT c.*, l.external_code AS level_code, l.stage,
        (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id) AS episode_count,
        (SELECT COALESCE(SUM(e.duration_sec), 0) FROM episodes e WHERE e.content_id = c.id) AS total_duration,
        COALESCE((SELECT SUM(cp.view_count) FROM content_progress cp WHERE cp.content_id = c.id), 0) AS total_views,
        0 AS favorite, 0 AS view_count
       FROM contents c JOIN levels l ON l.id = c.level_id
       WHERE ${where.join(' AND ')} ORDER BY c.updated_at DESC LIMIT 500`,
    )
    .all(...params);
  res.json({
    items: rows.map((r) => ({
      ...contentSummary(r, ''),
      episodeCount: r.episode_count,
      totalDurationSec: r.total_duration,
      totalViews: r.total_views,
      createdAt: r.created_at,
      updatedAt: r.updated_at,
    })),
  });
});

router.post('/admin/contents', authRequired, parentRequired, (req, res) => {
  const type = req.body.type === 'audio' ? 'audio' : req.body.type === 'video' ? 'video' : null;
  if (!type) return invalid(res, '内容类型必须是 video 或 audio');
  const title = cleanText(req.body.title, 80);
  if (!title) return invalid(res, '请填写标题');
  const levelId = asInt(req.body.levelId, 1, 24, 1);
  if (!learning.getLevel(levelId)) return invalid(res, '级别不存在');
  const id = `cnt_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
  const now = nowIso();
  db.prepare(
    `INSERT INTO contents (id, family_id, type, title, subtitle, description, cover_url, level_id,
      content_role, age_min, age_max, language, difficulty, category, tags, status, featured, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    req.auth.fid,
    type,
    title,
    cleanText(req.body.subtitle, 120),
    cleanText(req.body.description, 2000),
    cleanText(req.body.coverUrl, 500),
    levelId,
    req.body.contentRole === 'expand' ? 'expand' : 'core',
    asInt(req.body.ageMin, 0, 18, 2),
    asInt(req.body.ageMax, 1, 18, 12),
    ['zh', 'en'].includes(req.body.language) ? req.body.language : 'zh',
    asInt(req.body.difficulty, 1, 5, 3),
    cleanText(req.body.category, 40) || '启蒙',
    cleanText(req.body.tags, 300),
    ['draft', 'active', 'archived'].includes(req.body.status) ? req.body.status : 'draft',
    req.body.featured ? 1 : 0,
    now,
    now,
  );
  audit(req, 'content_create', { contentId: id, title, type });
  res.status(201).json({ content: contentDetail(id, req.auth.fid, '', true) });
});

router.get('/admin/contents/:contentId', authRequired, parentRequired, (req, res) => {
  const content = contentDetail(req.params.contentId, req.auth.fid, '', true);
  if (!content) return notFound(res, '没有找到这条内容');
  const stats = db
    .prepare(
      `SELECT COALESCE(SUM(e.duration_sec), 0) AS total_duration,
        COALESCE((SELECT SUM(cp.view_count) FROM content_progress cp WHERE cp.content_id = ?), 0) AS total_views
       FROM episodes e WHERE e.content_id = ?`,
    )
    .get(content.id, content.id);
  res.json({
    content: {
      ...content,
      totalDurationSec: stats.total_duration,
      totalViews: stats.total_views,
    },
  });
});

router.patch('/admin/contents/:contentId', authRequired, parentRequired, (req, res) => {
  const content = db
    .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
    .get(req.params.contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');
  const fields = [];
  const params = [];
  const textFields = {
    title: 80,
    subtitle: 120,
    description: 2000,
    coverUrl: 500,
    category: 40,
    tags: 300,
  };
  for (const [key, max] of Object.entries(textFields)) {
    if (req.body[key] === undefined) continue;
    if (key === 'title' && !cleanText(req.body[key], max)) return invalid(res, '标题不能为空');
    const column = key.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);
    fields.push(`${column} = ?`);
    params.push(cleanText(req.body[key], max));
  }
  if (req.body.levelId !== undefined) {
    const levelId = asInt(req.body.levelId, 1, 24, content.level_id);
    if (!learning.getLevel(levelId)) return invalid(res, '级别不存在');
    fields.push('level_id = ?');
    params.push(levelId);
  }
  if (req.body.contentRole !== undefined) {
    fields.push('content_role = ?');
    params.push(req.body.contentRole === 'expand' ? 'expand' : 'core');
  }
  if (req.body.status !== undefined) {
    if (!['draft', 'active', 'archived'].includes(req.body.status)) return invalid(res, '状态不合法');
    fields.push('status = ?');
    params.push(req.body.status);
  }
  if (req.body.featured !== undefined) {
    fields.push('featured = ?');
    params.push(req.body.featured ? 1 : 0);
  }
  if (req.body.ageMin !== undefined) {
    fields.push('age_min = ?');
    params.push(asInt(req.body.ageMin, 0, 18, content.age_min));
  }
  if (req.body.ageMax !== undefined) {
    fields.push('age_max = ?');
    params.push(asInt(req.body.ageMax, 1, 18, content.age_max));
  }
  if (req.body.type !== undefined && req.body.type !== content.type) {
    const episodes = db.prepare('SELECT COUNT(*) AS n FROM episodes WHERE content_id = ?').get(content.id).n;
    if (episodes > 0) return invalid(res, '已有节目时不能修改内容类型');
    fields.push('type = ?');
    params.push(req.body.type === 'audio' ? 'audio' : 'video');
  }
  if (fields.length === 0) return res.json({ content: contentDetail(content.id, req.auth.fid, '', true) });
  fields.push('updated_at = ?');
  params.push(nowIso(), content.id);
  db.prepare(`UPDATE contents SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  audit(req, 'content_update', { contentId: content.id });
  res.json({ content: contentDetail(content.id, req.auth.fid, '', true) });
});

router.delete('/admin/contents/:contentId', authRequired, parentRequired, (req, res) => {
  const content = db
    .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
    .get(req.params.contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');
  db.prepare("UPDATE contents SET status = 'archived', updated_at = ? WHERE id = ?").run(nowIso(), content.id);
  db.prepare("UPDATE episodes SET status = 'archived' WHERE content_id = ?").run(content.id);
  audit(req, 'content_archive', { contentId: content.id });
  res.json({ ok: true });
});

router.post('/admin/upload/cover', authRequired, parentRequired, imageUpload.single('file'), (req, res) => {
  if (!req.file) return invalid(res, '请选择图片');
  res.status(201).json({ url: `/media/uploads/images/${req.file.filename}` });
});

/* ================================================================== */
/* 资源导入（空架子设计：内容全部由用户提供）                            */
/* ================================================================== */

/**
 * 预览：解析 manifest，返回将导入什么、哪些问题。不写库。
 *
 * body: { text?: string, url?: string, sourceId?: string, probe?: boolean }
 *   text  —— 直接传 manifest 文本（上传文件时前端读成字符串）
 *   url   —— 传 manifest 地址，服务端去拉
 *   probe —— 是否抽查媒体可达性（默认 true）
 */
router.post(
  '/admin/resources/preview',
  authRequired,
  parentRequired,
  wrap(async (req, res) => {
    const rawText = String(req.body?.text || '').trim();
    const url = String(req.body?.url || '').trim();

    let text = rawText;
    if (!text && url) {
      try {
        text = await resources.fetchManifestFromUrl(url);
      } catch (e) {
        return invalid(res, `拉取 manifest 失败：${e.message}`);
      }
    }
    if (!text) return invalid(res, '请上传 manifest 文件或填写地址');

    const parsed = resources.parseManifest(text);

    // 可达性抽查（仅当解析无误时）
    let mediaCheck = [];
    if (parsed.ok && parsed.manifest && req.body?.probe !== false) {
      const urls = resources.collectMediaUrls(parsed.manifest, { limit: 15 });
      mediaCheck = await resources.probeMedia(urls, { limit: 15 });
    }

    res.json({
      ok: parsed.ok,
      errors: parsed.errors,
      warnings: parsed.warnings,
      stats: parsed.stats,
      name: parsed.manifest?.name || '',
      baseUrl: parsed.manifest?.baseUrl || '',
      media: mediaCheck,
      missing: mediaCheck.filter((m) => !m.ok).length,
    });
  }),
);

/**
 * 导入：解析并写入。可同时登记为一个资源源（便于日后同步/删除）。
 *
 * body: { text?/url?, name?, remember?: boolean }
 */
router.post(
  '/admin/resources/import',
  authRequired,
  parentRequired,
  wrap(async (req, res) => {
    const rawText = String(req.body?.text || '').trim();
    const url = String(req.body?.url || '').trim();

    let text = rawText;
    if (!text && url) {
      try {
        text = await resources.fetchManifestFromUrl(url);
      } catch (e) {
        return invalid(res, `拉取 manifest 失败：${e.message}`);
      }
    }
    if (!text) return invalid(res, '请上传 manifest 文件或填写地址');

    const parsed = resources.parseManifest(text);
    if (!parsed.ok) {
      return res.status(400).json({
        error: 'INVALID_MANIFEST',
        message: 'manifest 有误，未导入',
        errors: parsed.errors,
        warnings: parsed.warnings,
      });
    }

    // 登记为资源源（便于按源管理和删除）
    const remember = req.body?.remember !== false;
    let source = null;
    if (remember) {
      source = resources.createSource(req.auth.fid, {
        name: String(req.body?.name || parsed.manifest.name || '导入的资源').slice(0, 60),
        kind: url ? 'remote' : 'upload',
        url,
        baseUrl: parsed.manifest.baseUrl || '',
      });
    }

    let stats;
    try {
      stats = resources.importManifest(req.auth.fid, parsed.manifest, {
        sourceId: source?.id || 'm',
      });
    } catch (e) {
      if (source) resources.updateSourceSync(source.id, req.auth.fid, { error: String(e.message || e) });
      throw e;
    }

    if (source) resources.updateSourceSync(source.id, req.auth.fid, { counts: stats });
    audit(req, 'resources.import', { sourceId: source?.id || null, ...stats });

    res.status(201).json({
      ok: true,
      source,
      stats,
      warnings: parsed.warnings,
    });
  }),
);

/** 资源源列表 */
router.get('/admin/resources/sources', authRequired, parentRequired, (req, res) => {
  res.json({ items: resources.listSources(req.auth.fid) });
});

/** 新增资源源（只登记，不立即同步） */
router.post('/admin/resources/sources', authRequired, parentRequired, (req, res) => {
  const name = cleanText(req.body?.name, 60);
  const url = cleanText(req.body?.url, 1000);
  if (!name) return invalid(res, '请给资源源取个名字');
  if (url && !/^https?:\/\//i.test(url)) return invalid(res, '地址必须是 http(s) 开头');
  const source = resources.createSource(req.auth.fid, { name, kind: 'remote', url });
  audit(req, 'resources.source_add', { sourceId: source.id });
  res.status(201).json({ source });
});

/** 同步某个资源源 */
router.post(
  '/admin/resources/sources/:sourceId/sync',
  authRequired,
  parentRequired,
  wrap(async (req, res) => {
    const source = resources.getSource(req.params.sourceId, req.auth.fid);
    if (!source) return notFound(res, '没有找到这个资源源');
    if (!source.url) return invalid(res, '这个资源源没有地址，无法同步');

    let text;
    try {
      text = await resources.fetchManifestFromUrl(source.url);
    } catch (e) {
      resources.updateSourceSync(source.id, req.auth.fid, { error: `拉取失败：${e.message}` });
      return invalid(res, `拉取 manifest 失败：${e.message}`);
    }

    const parsed = resources.parseManifest(text);
    if (!parsed.ok) {
      resources.updateSourceSync(source.id, req.auth.fid, { error: parsed.errors.join('；') });
      return res.status(400).json({
        error: 'INVALID_MANIFEST',
        message: 'manifest 有误，未同步',
        errors: parsed.errors,
      });
    }

    const stats = resources.importManifest(req.auth.fid, parsed.manifest, { sourceId: source.id });
    resources.updateSourceSync(source.id, req.auth.fid, { counts: stats });
    audit(req, 'resources.sync', { sourceId: source.id, ...stats });

    res.json({ ok: true, source: resources.getSource(source.id, req.auth.fid), stats });
  }),
);

/** 删除资源源。query.purge=1 时连内容一起删。 */
router.delete('/admin/resources/sources/:sourceId', authRequired, parentRequired, (req, res) => {
  const source = resources.getSource(req.params.sourceId, req.auth.fid);
  if (!source) return notFound(res, '没有找到这个资源源');

  let purged = null;
  if (req.query.purge === '1' || req.query.purge === 'true') {
    purged = resources.purgeSourceData(source.id, req.auth.fid);
  }
  resources.archiveSource(source.id, req.auth.fid);
  audit(req, 'resources.source_remove', { sourceId: source.id, purge: Boolean(purged) });
  res.json({ ok: true, purged });
});

/** 当前资源库概况 */
router.get('/admin/resources/overview', authRequired, parentRequired, (req, res) => {
  const fid = req.auth.fid;
  const q = (sql, ...a) => db.prepare(sql).get(...a)?.n ?? 0;
  res.json({
    contents: q("SELECT COUNT(1) AS n FROM contents WHERE family_id = ? AND status='active'", fid),
    episodes: q(
      "SELECT COUNT(1) AS n FROM episodes e JOIN contents c ON c.id=e.content_id WHERE c.family_id = ? AND e.status='active'",
      fid,
    ),
    words: q("SELECT COUNT(1) AS n FROM words WHERE family_id = ? AND status='active'", fid),
    withMedia: q(
      "SELECT COUNT(1) AS n FROM episodes e JOIN contents c ON c.id=e.content_id WHERE c.family_id = ? AND e.status='active' AND e.media_url IS NOT NULL AND e.media_url <> ''",
      fid,
    ),
    withSubtitle: q(
      "SELECT COUNT(DISTINCT s.episode_id) AS n FROM episode_subtitles s JOIN episodes e ON e.id=s.episode_id JOIN contents c ON c.id=e.content_id WHERE c.family_id = ?",
      fid,
    ),
    sources: resources.listSources(fid).length,
  });
});

router.post(
  '/admin/contents/:contentId/episodes',
  authRequired,
  parentRequired,
  mediaUpload.single('file'),
  wrap(async (req, res) => {
    const content = db
      .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
      .get(req.params.contentId, req.auth.fid);
    if (!content) {
      if (req.file) fs.unlink(req.file.path, () => {});
      return notFound(res, '没有找到这条内容');
    }
    if (!req.file) return invalid(res, '请选择视频或音频文件');
    const ext = path.extname(req.file.filename).toLowerCase();
    const isVideo = ['.mp4', '.m4v', '.webm', '.mov'].includes(ext) || /^video\//.test(req.file.mimetype || '');
    if ((content.type === 'video') !== isVideo) {
      fs.unlink(req.file.path, () => {});
      return invalid(res, content.type === 'video' ? '这条内容需要视频文件' : '这条内容需要音频文件');
    }
    const duration = await probeDuration(req.file.path, req.body.durationSec);
    const episodeNo = asInt(
      req.body.episodeNo,
      1,
      9999,
      (db.prepare('SELECT COALESCE(MAX(episode_no), 0) + 1 AS n FROM episodes WHERE content_id = ?').get(content.id).n),
    );
    const relative = `uploads/${req.file.filename}`;
    let mediaPath = relative;
    let mediaUrl = null;
    if (config.storageMode === 'oss' && ossStatus().configured) {
      const key = `media/${content.id}/${req.file.filename}`;
      await putObject(key, req.file.path, req.file.mimetype || mimeFor(req.file.filename));
      mediaPath = key;
      mediaUrl = null;
      fs.unlink(req.file.path, () => {});
    }
    const id = `ep_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
    db.prepare(
      `INSERT INTO episodes (id, content_id, title, episode_no, duration_sec, media_path, media_url, cover_url,
        subtitle_url, intro_end_sec, outro_start_sec, sort, status, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?)`,
    ).run(
      id,
      content.id,
      cleanText(req.body.title, 120) || path.basename(req.file.originalname || '节目'),
      episodeNo,
      duration,
      mediaPath,
      mediaUrl,
      cleanText(req.body.coverUrl, 500) || content.cover_url,
      cleanText(req.body.subtitleUrl, 500) || null,
      asInt(req.body.introEndSec, 0, 6 * 60 * 60, 0),
      asInt(req.body.outroStartSec, 0, 6 * 60 * 60, 0),
      episodeNo,
      nowIso(),
    );
    db.prepare("UPDATE contents SET status = CASE WHEN status = 'draft' THEN 'active' ELSE status END, updated_at = ? WHERE id = ?").run(
      nowIso(),
      content.id,
    );
    audit(req, 'episode_upload', { contentId: content.id, episodeId: id, duration, size: req.file.size });
    res.status(201).json({ episode: contentDetail(content.id, req.auth.fid, '', true).episodes.find((e) => e.id === id) });
  }),
);

router.post('/admin/contents/:contentId/episodes/external', authRequired, parentRequired, (req, res) => {
  const content = db
    .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
    .get(req.params.contentId, req.auth.fid);
  if (!content) return notFound(res, '没有找到这条内容');
  const mediaUrl = cleanText(req.body.mediaUrl, 1000);
  if (!/^https?:\/\//i.test(mediaUrl)) return invalid(res, '外链地址需要以 http:// 或 https:// 开头');
  const durationSec = asInt(req.body.durationSec, 0, 6 * 60 * 60, 0);
  if (durationSec <= 0) return invalid(res, '外链节目需要填写时长（秒）');
  const episodeNo = asInt(
    req.body.episodeNo,
    1,
    9999,
    db.prepare('SELECT COALESCE(MAX(episode_no), 0) + 1 AS n FROM episodes WHERE content_id = ?').get(content.id).n,
  );
  const id = `ep_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
  db.prepare(
    `INSERT INTO episodes (id, content_id, title, episode_no, duration_sec, media_path, media_url, cover_url,
      subtitle_url, intro_end_sec, outro_start_sec, sort, status, created_at)
     VALUES (?, ?, ?, ?, ?, NULL, ?, ?, NULL, ?, ?, ?, 'active', ?)`,
  ).run(
    id,
    content.id,
    cleanText(req.body.title, 120) || `第 ${episodeNo} 集`,
    episodeNo,
    durationSec,
    mediaUrl,
    cleanText(req.body.coverUrl, 500) || content.cover_url,
    asInt(req.body.introEndSec, 0, 6 * 60 * 60, 0),
    asInt(req.body.outroStartSec, 0, 6 * 60 * 60, 0),
    episodeNo,
    nowIso(),
  );
  db.prepare("UPDATE contents SET status = CASE WHEN status = 'draft' THEN 'active' ELSE status END, updated_at = ? WHERE id = ?").run(
    nowIso(),
    content.id,
  );
  audit(req, 'episode_external', { contentId: content.id, episodeId: id, mediaUrl: mediaUrl.slice(0, 200) });
  res.status(201).json({ episode: contentDetail(content.id, req.auth.fid, '', true).episodes.find((e) => e.id === id) });
});

router.post(
  '/admin/episodes/:episodeId/subtitles',
  authRequired,
  parentRequired,
  subtitleUpload.single('file'),
  wrap(async (req, res) => {
    const episode = db
      .prepare(
        `SELECT e.*, c.family_id FROM episodes e JOIN contents c ON c.id = e.content_id
         WHERE e.id = ? AND c.family_id = ?`,
      )
      .get(req.params.episodeId, req.auth.fid);
    if (!episode) {
      if (req.file) fs.unlink(req.file.path, () => {});
      return notFound(res, '没有找到这个节目');
    }
    let url = '';
    if (req.file) {
      url = `/media/uploads/subtitles/${req.file.filename}`;
    } else {
      url = cleanText(req.body.url, 1000);
      if (!/^https?:\/\//i.test(url) && !url.startsWith('/media/')) {
        return invalid(res, '请上传 VTT/SRT 文件，或填写 http(s) 字幕地址');
      }
    }
    const lang = ['zh', 'en', 'bilingual', 'other'].includes(String(req.body.lang))
      ? String(req.body.lang)
      : 'zh';
    const isDefault = req.body.isDefault === '1' || req.body.isDefault === true;
    if (isDefault) {
      db.prepare('UPDATE episode_subtitles SET is_default = 0 WHERE episode_id = ?').run(episode.id);
    }
    const id = `sub_${crypto.randomUUID().replace(/-/g, '').slice(0, 16)}`;
    db.prepare(
      `INSERT INTO episode_subtitles (id, episode_id, lang, label, url, is_default, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ).run(
      id,
      episode.id,
      lang,
      cleanText(req.body.label, 40) || (lang === 'en' ? 'English' : lang === 'bilingual' ? '中英双语' : '中文字幕'),
      url,
      isDefault ? 1 : 0,
      nowIso(),
    );
    audit(req, 'subtitle_add', { episodeId: episode.id, subtitleId: id, lang });
    res.status(201).json({
      subtitle: subtitleTracksFor(episode.id, episode.subtitle_url).find((s) => s.id === id),
      subtitles: subtitleTracksFor(episode.id, episode.subtitle_url),
    });
  }),
);

router.delete('/admin/subtitles/:subtitleId', authRequired, parentRequired, (req, res) => {
  const row = db
    .prepare(
      `SELECT s.*, c.family_id FROM episode_subtitles s
       JOIN episodes e ON e.id = s.episode_id JOIN contents c ON c.id = e.content_id
       WHERE s.id = ? AND c.family_id = ?`,
    )
    .get(req.params.subtitleId, req.auth.fid);
  if (!row) return notFound(res, '没有找到这条字幕');
  db.prepare('DELETE FROM episode_subtitles WHERE id = ?').run(row.id);
  if (row.url.startsWith('/media/uploads/subtitles/')) {
    const file = path.join(UPLOAD_DIR, 'subtitles', path.basename(row.url));
    fs.unlink(file, () => {});
  }
  audit(req, 'subtitle_delete', { episodeId: row.episode_id, subtitleId: row.id });
  res.json({ ok: true, subtitles: subtitleTracksFor(row.episode_id, null) });
});

router.patch('/admin/episodes/:episodeId', authRequired, parentRequired, (req, res) => {
  const episode = db
    .prepare(
      `SELECT e.*, c.family_id FROM episodes e JOIN contents c ON c.id = e.content_id
       WHERE e.id = ? AND c.family_id = ?`,
    )
    .get(req.params.episodeId, req.auth.fid);
  if (!episode) return notFound(res, '没有找到这个节目');
  const fields = [];
  const params = [];
  if (req.body.title !== undefined) {
    const title = cleanText(req.body.title, 120);
    if (!title) return invalid(res, '标题不能为空');
    fields.push('title = ?');
    params.push(title);
  }
  if (req.body.durationSec !== undefined) {
    fields.push('duration_sec = ?');
    params.push(asInt(req.body.durationSec, 0, 6 * 60 * 60, episode.duration_sec));
  }
  if (req.body.coverUrl !== undefined) {
    fields.push('cover_url = ?');
    params.push(cleanText(req.body.coverUrl, 500));
  }
  if (req.body.status !== undefined) {
    fields.push('status = ?');
    params.push(req.body.status === 'archived' ? 'archived' : 'active');
  }
  if (req.body.episodeNo !== undefined) {
    fields.push('episode_no = ?');
    params.push(asInt(req.body.episodeNo, 1, 9999, episode.episode_no));
  }
  if (req.body.introEndSec !== undefined) {
    fields.push('intro_end_sec = ?');
    params.push(asInt(req.body.introEndSec, 0, 6 * 60 * 60, episode.intro_end_sec || 0));
  }
  if (req.body.outroStartSec !== undefined) {
    fields.push('outro_start_sec = ?');
    params.push(asInt(req.body.outroStartSec, 0, 6 * 60 * 60, episode.outro_start_sec || 0));
  }
  if (req.body.subtitleUrl !== undefined) {
    fields.push('subtitle_url = ?');
    params.push(cleanText(req.body.subtitleUrl, 500) || null);
  }
  if (req.body.mediaUrl !== undefined) {
    const mediaUrl = cleanText(req.body.mediaUrl, 1000);
    if (mediaUrl && !/^https?:\/\//i.test(mediaUrl)) return invalid(res, '外链地址需要以 http:// 或 https:// 开头');
    fields.push('media_url = ?', 'media_path = ?');
    params.push(mediaUrl || null, mediaUrl ? null : episode.media_path);
  }
  if (fields.length === 0) return res.json({ ok: true });
  params.push(episode.id);
  db.prepare(`UPDATE episodes SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  audit(req, 'episode_update', { episodeId: episode.id });
  res.json({ ok: true });
});

router.delete('/admin/episodes/:episodeId', authRequired, parentRequired, (req, res) => {
  const episode = db
    .prepare(
      `SELECT e.*, c.family_id FROM episodes e JOIN contents c ON c.id = e.content_id
       WHERE e.id = ? AND c.family_id = ?`,
    )
    .get(req.params.episodeId, req.auth.fid);
  if (!episode) return notFound(res, '没有找到这个节目');
  db.prepare("UPDATE episodes SET status = 'archived' WHERE id = ?").run(episode.id);
  audit(req, 'episode_archive', { episodeId: episode.id });
  res.json({ ok: true });
});

router.get('/admin/templates', authRequired, parentRequired, (req, res) => {
  const levels = learning.getLevels();
  const items = levels.map((level) => {
    const templates = db
      .prepare('SELECT * FROM plan_templates WHERE level_id = ? AND active = 1 ORDER BY id')
      .all(level.id);
    return {
      level,
      templates: templates.map((t) => ({
        id: t.id,
        name: t.name,
        weekdayType: t.weekday_type,
        items: db
          .prepare('SELECT * FROM plan_template_items WHERE template_id = ? ORDER BY sort, id')
          .all(t.id)
          .map((i) => ({
            id: i.id,
            mediaType: i.media_type,
            role: i.role,
            required: Boolean(i.required),
            count: i.count,
            targetMin: i.target_min,
            sort: i.sort,
          })),
      })),
    };
  });
  res.json({ levels: items });
});

router.put('/admin/templates/:levelId', authRequired, parentRequired, (req, res) => {
  const levelId = asInt(req.params.levelId, 1, 24, 1);
  const level = learning.getLevel(levelId);
  if (!level) return notFound(res, '级别不存在');
  const incoming = Array.isArray(req.body.items) ? req.body.items : [];
  if (incoming.length === 0) return invalid(res, '至少保留一个计划项');
  if (incoming.length > 12) return invalid(res, '计划项最多 12 个');
  let template = db.prepare('SELECT * FROM plan_templates WHERE level_id = ? AND active = 1 ORDER BY id').get(levelId);
  if (!template) {
    const id = `tpl_level_${levelId}_${crypto.randomBytes(3).toString('hex')}`;
    db.prepare(
      `INSERT INTO plan_templates (id, level_id, name, weekday_type, active, created_at) VALUES (?, ?, ?, 'all', 1, ?)`,
    ).run(id, levelId, `${level.external_code} 每日计划`, nowIso());
    template = db.prepare('SELECT * FROM plan_templates WHERE id = ?').get(id);
  }
  db.exec('BEGIN IMMEDIATE');
  try {
    db.prepare('DELETE FROM plan_template_items WHERE template_id = ?').run(template.id);
    let sort = 10;
    for (const item of incoming) {
      const mediaType = item.mediaType === 'audio' ? 'audio' : 'video';
      const role = item.role === 'expand' ? 'expand' : 'core';
      const required = item.required === false || item.required === 0 ? 0 : 1;
      const count = asInt(item.count, 0, 3, 1);
      const targetMin = asInt(item.targetMin, 1, 120, 10);
      db.prepare(
        `INSERT INTO plan_template_items (id, template_id, media_type, role, required, count, target_min, sort)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      ).run(
        `tpi_${crypto.randomUUID().replace(/-/g, '').slice(0, 12)}`,
        template.id,
        mediaType,
        role,
        required,
        count,
        targetMin,
        sort,
      );
      sort += 10;
    }
    if (req.body.name) {
      db.prepare('UPDATE plan_templates SET name = ? WHERE id = ?').run(cleanText(req.body.name, 80), template.id);
    }
    db.exec('COMMIT');
  } catch (error) {
    db.exec('ROLLBACK');
    throw error;
  }
  audit(req, 'template_update', { levelId, items: incoming.length });
  const templates = db.prepare('SELECT * FROM plan_templates WHERE level_id = ? AND active = 1 ORDER BY id').all(levelId);
  res.json({
    level,
    templates: templates.map((t) => ({
      id: t.id,
      name: t.name,
      weekdayType: t.weekday_type,
      items: db
        .prepare('SELECT * FROM plan_template_items WHERE template_id = ? ORDER BY sort, id')
        .all(t.id)
        .map((i) => ({
          id: i.id,
          mediaType: i.media_type,
          role: i.role,
          required: Boolean(i.required),
          count: i.count,
          targetMin: i.target_min,
          sort: i.sort,
        })),
    })),
  });
});

router.get('/health', (req, res) => {
  res.json({
    ok: true,
    app: config.appName,
    version: '1.0.0',
    time: nowIso(),
    logicalDate: logicalDate(),
    storageMode: config.storageMode,
    ossConfigured: ossStatus().configured,
  });
});
