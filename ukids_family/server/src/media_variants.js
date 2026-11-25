/**
 * 阶段 2：剧集多版本媒体。
 *
 * 一个剧集可以挂多个媒体版本，用于：
 *  - 多音轨：同一条视频带中文/英文音轨
 *  - 清晰度：同一集有 720p / 1080p
 *  - 线路：同一集有主线路 / 备用线路
 *
 * 播放器选择策略（客户端）：
 *  1. 优先选 is_default 的
 *  2. 然后按音轨偏好、清晰度偏好、线路顺序
 * 服务端只负责存储与排序，不在播放时做决策。
 */
import { db } from './db.js';
import { nowIso } from './time.js';

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeMedia(row) {
  if (!row) return null;
  return {
    id: row.id,
    episodeId: row.episode_id,
    lineNo: row.line_no,
    lineName: row.line_name,
    quality: row.quality,
    widthPx: row.width_px,
    heightPx: row.height_px,
    bitrateKbps: row.bitrate_kbps,
    audioTrack: row.audio_track,
    audioTrackName: row.audio_track_name,
    mediaPath: row.media_path,
    mediaUrl: row.media_url,
    isDefault: Boolean(row.is_default),
    status: row.status,
  };
}

/** 列出某集的全部媒体版本。 */
export function listForEpisode(episodeId) {
  return db
    .prepare(
      `SELECT * FROM episode_media
       WHERE episode_id = ? AND status = 'active'
       ORDER BY is_default DESC, line_no, bitrate_kbps DESC`,
    )
    .all(episodeId)
    .map(serializeMedia);
}

/**
 * 把媒体版本整理成播放器需要的结构：
 * { lines: [{no,name,qualities:[...]}], audioTracks: [{code,name}], defaultMediaId }
 */
export function playbackOptions(episodeId) {
  const list = listForEpisode(episodeId);
  if (!list.length) {
    return { lines: [], audioTracks: [], defaultMediaId: null, hasVariants: false };
  }

  const lineMap = new Map();
  const trackMap = new Map();
  for (const m of list) {
    if (!lineMap.has(m.lineNo)) {
      lineMap.set(m.lineNo, {
        no: m.lineNo,
        name: m.lineName || `线路 ${m.lineNo}`,
        qualities: [],
      });
    }
    lineMap.get(m.lineNo).qualities.push({
      id: m.id,
      quality: m.quality,
      widthPx: m.widthPx,
      heightPx: m.heightPx,
      bitrateKbps: m.bitrateKbps,
      audioTrack: m.audioTrack,
      isDefault: m.isDefault,
    });
    if (m.audioTrack) {
      trackMap.set(m.audioTrack, m.audioTrackName || m.audioTrack);
    }
  }

  const def = list.find((m) => m.isDefault) || list[0];
  return {
    lines: [...lineMap.values()].sort((a, b) => a.no - b.no),
    audioTracks: [...trackMap.entries()].map(([code, name]) => ({ code, name })),
    defaultMediaId: def.id,
    hasVariants: list.length > 1,
  };
}

/** 取某条媒体记录（播放时按 id 解析真实地址）。 */
export function getMedia(mediaId) {
  return serializeMedia(db.prepare('SELECT * FROM episode_media WHERE id = ?').get(mediaId));
}

export function createMedia(episodeId, body) {
  const id = uid('media');
  const now = nowIso();
  // 如果设为默认，先清掉其它默认
  if (body.isDefault) {
    db.prepare('UPDATE episode_media SET is_default = 0 WHERE episode_id = ?').run(episodeId);
  }
  db.prepare(
    `INSERT INTO episode_media (id, episode_id, line_no, line_name, quality, width_px, height_px,
      bitrate_kbps, audio_track, audio_track_name, media_path, media_url, is_default, status, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?)`,
  ).run(
    id,
    episodeId,
    Number(body.lineNo) || 1,
    String(body.lineName || '').trim(),
    String(body.quality || 'auto').trim(),
    Number(body.widthPx) || 0,
    Number(body.heightPx) || 0,
    Number(body.bitrateKbps) || 0,
    String(body.audioTrack || '').trim(),
    String(body.audioTrackName || '').trim(),
    body.mediaPath || null,
    body.mediaUrl || null,
    body.isDefault ? 1 : 0,
    now,
  );
  return getMedia(id);
}

export function updateMedia(mediaId, body) {
  const row = db.prepare('SELECT * FROM episode_media WHERE id = ?').get(mediaId);
  if (!row) return null;
  if (body.isDefault) {
    db.prepare('UPDATE episode_media SET is_default = 0 WHERE episode_id = ?').run(row.episode_id);
  }
  const map = {
    lineNo: 'line_no',
    lineName: 'line_name',
    quality: 'quality',
    widthPx: 'width_px',
    heightPx: 'height_px',
    bitrateKbps: 'bitrate_kbps',
    audioTrack: 'audio_track',
    audioTrackName: 'audio_track_name',
    mediaPath: 'media_path',
    mediaUrl: 'media_url',
    status: 'status',
  };
  const fields = [];
  const params = [];
  for (const [k, col] of Object.entries(map)) {
    if (body[k] === undefined) continue;
    fields.push(`${col} = ?`);
    params.push(body[k]);
  }
  if (body.isDefault !== undefined) {
    fields.push('is_default = ?');
    params.push(body.isDefault ? 1 : 0);
  }
  if (!fields.length) return row;
  params.push(mediaId);
  db.prepare(`UPDATE episode_media SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  return getMedia(mediaId);
}

export function deleteMedia(mediaId) {
  return db
    .prepare("UPDATE episode_media SET status = 'archived' WHERE id = ?")
    .run(mediaId).changes > 0;
}
