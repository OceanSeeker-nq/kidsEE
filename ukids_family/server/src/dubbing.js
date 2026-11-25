/**
 * 阶段 1.7：剧情配音。
 *
 * 玩法：选一集里的一段 → 静音看一遍 → 跟着录自己的声音 → 一起回放对比。
 * 这是原版最吸引孩子的互动之一，也是口语练习里最自然的形式：
 * 不是「跟读一个单词」，而是「演一个角色」。
 *
 * 技术取舍：
 *   - **不做服务端视频合成**。2C4G 跑 ffmpeg 合成 1 分钟视频要几十秒，
 *     孩子点完要等很久，体验很差。
 *   - 改为存「原片区间 + 录音文件」，回放时播放器同时拉起两路：
 *     视频原声静音 + 录音作音轨。合成感一样，但**零等待**。
 *   - 录音复用现有的 recordings 目录与上传管道。
 */
import fs from 'node:fs';
import path from 'node:path';

import { db } from './db.js';
import { DATA_DIR } from './config.js';
import { nowIso } from './time.js';

export const DUBBING_DIR = path.join(DATA_DIR, 'dubbing');

/** 片段最长 90 秒：太长孩子记不住台词，也拖慢上传。 */
export const MAX_CLIP_SEC = 90;
export const MIN_CLIP_SEC = 3;

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

function ensureDir() {
  fs.mkdirSync(DUBBING_DIR, { recursive: true });
}

export function serializeWork(row) {
  if (!row) return null;
  return {
    id: row.id,
    profileId: row.profile_id,
    episodeId: row.episode_id,
    title: row.title || '',
    startSec: row.start_sec,
    endSec: row.end_sec,
    audioUrl: row.audio_path ? `/api/dubbing/${row.id}/audio` : '',
    durationMs: row.duration_ms,
    createdAt: row.created_at,
  };
}

/** 校验区间，返回 { startSec, endSec } 或 { error }。 */
export function validateClip(startSec, endSec, episodeDuration) {
  const start = Math.max(0, Number(startSec) || 0);
  const end = Number(endSec) || 0;
  if (end <= start) return { error: 'INVALID_RANGE' };
  const len = end - start;
  if (len < MIN_CLIP_SEC) return { error: 'TOO_SHORT' };
  if (len > MAX_CLIP_SEC) return { error: 'TOO_LONG' };
  if (episodeDuration > 0 && start >= episodeDuration) return { error: 'OUT_OF_RANGE' };
  return { startSec: start, endSec: end };
}

/** 保存一个配音作品（含音频文件）。 */
export function saveWork(profileId, episodeId, { title, startSec, endSec, buffer, ext = 'webm' }) {
  ensureDir();
  const id = uid('dub');
  const fileName = `${id}.${ext}`;
  const filePath = path.join(DUBBING_DIR, fileName);
  fs.writeFileSync(filePath, buffer);

  const now = nowIso();
  db.prepare(
    `INSERT INTO dubbing_works
     (id, profile_id, episode_id, title, start_sec, end_sec, audio_path, duration_ms, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    profileId,
    episodeId,
    String(title || '').slice(0, 60),
    startSec,
    endSec,
    fileName,
    Math.round((endSec - startSec) * 1000),
    now,
  );
  return serializeWork(db.prepare('SELECT * FROM dubbing_works WHERE id = ?').get(id));
}

export function listWorks(profileId, limit = 30) {
  const rows = db
    .prepare(
      `SELECT * FROM dubbing_works WHERE profile_id = ? ORDER BY created_at DESC LIMIT ?`,
    )
    .all(profileId, Math.min(Math.max(Number(limit) || 30, 1), 100));
  return rows.map(serializeWork);
}

export function getWork(id, profileId) {
  const row = db
    .prepare('SELECT * FROM dubbing_works WHERE id = ? AND profile_id = ?')
    .get(id, profileId);
  return row ? serializeWork(row) : null;
}

/** 录音文件绝对路径（用于 stream/sendFile）。 */
export function workAudioPath(id, profileId) {
  const row = db
    .prepare('SELECT * FROM dubbing_works WHERE id = ? AND profile_id = ?')
    .get(id, profileId);
  if (!row || !row.audio_path) return null;
  const full = path.join(DUBBING_DIR, row.audio_path);
  if (!fs.existsSync(full)) return null;
  return full;
}

export function deleteWork(id, profileId) {
  const row = db
    .prepare('SELECT * FROM dubbing_works WHERE id = ? AND profile_id = ?')
    .get(id, profileId);
  if (!row) return false;
  // 先删文件，再删记录；文件删失败也算删除（记录优先）
  try {
    if (row.audio_path) {
      const full = path.join(DUBBING_DIR, row.audio_path);
      if (fs.existsSync(full)) fs.unlinkSync(full);
    }
  } catch {
    /* 忽略 */
  }
  db.prepare('DELETE FROM dubbing_works WHERE id = ?').run(id);
  return true;
}
