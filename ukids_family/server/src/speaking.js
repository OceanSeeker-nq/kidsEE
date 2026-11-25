/**
 * 阶段 1：跟读录音 + 本地规则打分。
 *
 * 为什么用规则分而不是云端评测：
 *  - 家庭版不接第三方 ASR，避免额外费用与隐私外泄；
 *  - 规则分基于「时长是否合理 / 是否过短 / 是否有静音 / 录音长度与目标文本匹配度」，
 *    目的是鼓励孩子开口，而不是精确打分。
 *  - 若日后要接真实评测，只需替换 scoreRecording 内部实现。
 */
import fs from 'node:fs';
import path from 'node:path';
import { db } from './db.js';
import { DATA_DIR } from './config.js';
import { nowIso, logicalDate, localDayUtcRange } from './time.js';

export const RECORDING_DIR = path.join(DATA_DIR, 'recordings');

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function ensureRecordingDir() {
  fs.mkdirSync(RECORDING_DIR, { recursive: true });
}

/**
 * 本地规则打分。
 *
 * ❗ 这叫「**开口分**」，不是「发音准确度」。
 * 我们只判断：有没有好好开口、语速是否匹配、有没有卡顿。
 * 读错词但语速音量正常也会拿到不错的分数 —— 这是设计如此，
 * 因为家庭版不接 ASR。前端 UI 必须把这层语义说清楚。
 *
 * @param {number} durationMs 录音时长
 * @param {string} targetText 目标文本（单词或句子）
 * @param {object} meta 额外信息：峰值音量(0-1)、静音占比(0-1)
 * @returns {{score:number, detail:object}}
 */
export function scoreRecording(durationMs, targetText, meta = {}) {
  const text = String(targetText || '').trim();
  // 预期时长：按字符数估算，每个字符约 90ms，最少 400ms
  const expectedMs = Math.max(400, text.length * 90);
  const peak = typeof meta.peak === 'number' ? meta.peak : null;
  const silenceRatio = typeof meta.silenceRatio === 'number' ? meta.silenceRatio : null;

  const detail = { kind: 'speaking_effort' };

  // 1) 时长匹配度 0-40
  //    理想区间 [0.7x, 1.8x]；超出两边都按偏离度线性扣分。
  //    比之前“太短才扣”严格得多：读得过快/过慢都不该拿满分。
  const ratio = expectedMs > 0 ? durationMs / expectedMs : 1;
  let durationScore;
  if (ratio >= 0.7 && ratio <= 1.8) {
    // 落在理想区间，越靠近 1.0 越高
    const centered = 1 - Math.abs(ratio - 1.15) / 0.75;
    durationScore = 30 + Math.round(Math.max(0, centered) * 10);
  } else if (ratio < 0.7) {
    durationScore = Math.max(0, Math.round((ratio / 0.7) * 30));
    detail.tooShort = true;
  } else {
    // 太长：超出越多扣越多，最低 10 分
    durationScore = Math.max(10, Math.round(30 - (ratio - 1.8) * 8));
    detail.tooLong = true;
  }
  detail.duration = durationScore;
  detail.expectedMs = expectedMs;
  detail.actualMs = durationMs;

  // 2) 音量 0-30：没声音直接 0
  //
  // B2（诚实化）：以前没传 peak 时恒给 25 分中性分，导致「大喊」和「小声嘟嘴」
  // 分数一模一样。现在前端会上传真实峰值，分数会真的跟着音量走。
  //
  // 但下限抬高：这是给 3–8 岁孩子用的。设备麦克风差异大，孩子也可能只是害羞。
  // 所以「声音很小」给 16 分（而不是 12），“完全没声音”才给 0——
  // 让大声和小声能拉开差距，又不至于让一个已开口的孩子捡到 30 分这种打击性总分。
  let volumeScore = 25; // 未提供时给中性分
  if (peak !== null) {
    if (peak < 0.02) {
      volumeScore = 0;
      detail.silent = true;
    } else if (peak < 0.08) {
      volumeScore = 16;
      detail.quiet = true;
    } else if (peak < 0.2) {
      volumeScore = 24;
    } else {
      volumeScore = 30;
    }
  }
  detail.volume = volumeScore;

  // 3) 连续性 0-30：静音过多扣分
  // 同上，下限从 5 抬到 10：中间停顿多说明在想词，不是不会，不该一棍子打死。
  let flowScore = 28;
  if (silenceRatio !== null) {
    if (silenceRatio > 0.8) {
      flowScore = 10;
      detail.fragmented = true;
    } else if (silenceRatio > 0.5) {
      flowScore = 18;
    } else {
      flowScore = 30;
    }
  }
  detail.flow = flowScore;

  const score = Math.max(0, Math.min(100, durationScore + volumeScore + flowScore));
  return { score, detail };
}

export function serializeRecording(row) {
  if (!row) return null;
  return {
    id: row.id,
    wordId: row.word_id,
    episodeId: row.episode_id,
    targetText: row.target_text,
    durationMs: row.duration_ms,
    score: row.score,
    scoreDetail: row.score_detail ? safeJson(row.score_detail) : null,
    url: row.file_path ? `/api/recordings/${row.id}/audio` : '',
    createdAt: row.created_at,
  };
}

function safeJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

export function saveRecording(profileId, { wordId, episodeId, targetText, buffer, ext, durationMs, meta }) {
  ensureRecordingDir();
  const id = uid('rec');
  const safeExt = /^[a-z0-9]{2,5}$/i.test(ext || '') ? ext : 'webm';
  const fileName = `${id}.${safeExt}`;
  const filePath = path.join(RECORDING_DIR, fileName);
  fs.writeFileSync(filePath, buffer);

  const { score, detail } = scoreRecording(durationMs, targetText, meta);

  db.prepare(
    `INSERT INTO recordings (id, profile_id, word_id, episode_id, target_text, file_path,
      duration_ms, score, score_detail, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    id,
    profileId,
    wordId || null,
    episodeId || null,
    String(targetText || ''),
    fileName,
    Number(durationMs) || 0,
    score,
    JSON.stringify(detail),
    nowIso(),
  );

  return serializeRecording(
    db.prepare('SELECT * FROM recordings WHERE id = ?').get(id),
  );
}

export function listRecordings(profileId, limit = 50) {
  const rows = db
    .prepare(
      'SELECT * FROM recordings WHERE profile_id = ? ORDER BY created_at DESC LIMIT ?',
    )
    .all(profileId, Math.min(Math.max(limit, 1), 200));
  return rows.map(serializeRecording);
}

export function getRecordingFile(profileId, recordingId) {
  const row = db
    .prepare('SELECT * FROM recordings WHERE id = ? AND profile_id = ?')
    .get(recordingId, profileId);
  if (!row || !row.file_path) return null;
  const filePath = path.join(RECORDING_DIR, row.file_path);
  if (!fs.existsSync(filePath)) return null;
  return { filePath, row };
}

export function deleteRecording(profileId, recordingId) {
  const row = db
    .prepare('SELECT * FROM recordings WHERE id = ? AND profile_id = ?')
    .get(recordingId, profileId);
  if (!row) return false;
  if (row.file_path) {
    const filePath = path.join(RECORDING_DIR, row.file_path);
    try {
      if (fs.existsSync(filePath)) fs.unlinkSync(filePath);
    } catch {
      /* 文件删不掉不影响记录删除 */
    }
  }
  db.prepare('DELETE FROM recordings WHERE id = ?').run(recordingId);
  return true;
}

/** 今日开口次数（用于启蒙报告）。
 *
 * created_at 存的是 UTC ISO（如 2026-11-23T23:18:26.428Z），
 * 而 date 参数是 logicalDate()（默认 Asia/Shanghai，比 UTC 早 8 小时）。
 * 直接 `date(created_at) = ?` 或按本地字符串比都会差一天，
 * 所以统一换算到 UTC 区间再比：
 *   本地 [day 00:00, day+1 00:00) = UTC [day-8h, day+1-8h)
 */
export function speakingStats(profileId, date) {
  const day = date || logicalDate();
  const { start, end } = localDayUtcRange(day);
  const row = db
    .prepare(
      `SELECT COUNT(*) AS n, COALESCE(AVG(score), 0) AS avgScore, COALESCE(MAX(score), 0) AS bestScore
       FROM recordings WHERE profile_id = ? AND created_at >= ? AND created_at < ?`,
    )
    .get(profileId, start, end);
  return {
    count: row?.n || 0,
    avgScore: Math.round(row?.avgScore || 0),
    bestScore: row?.bestScore || 0,
  };
}
