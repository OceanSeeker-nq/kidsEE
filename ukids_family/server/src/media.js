import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { config, MEDIA_DIR, UPLOAD_DIR } from './config.js';

const execFileAsync = promisify(execFile);
const MEDIA_TOKEN_TTL = 60 * 60 * 4;

const MIME = {
  '.mp4': 'video/mp4',
  '.m4v': 'video/mp4',
  '.webm': 'video/webm',
  '.mov': 'video/quicktime',
  '.mp3': 'audio/mpeg',
  '.m4a': 'audio/mp4',
  '.aac': 'audio/aac',
  '.wav': 'audio/wav',
  '.ogg': 'audio/ogg',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
};

export function mimeFor(filePath) {
  return MIME[path.extname(filePath).toLowerCase()] || 'application/octet-stream';
}

function mediaSignature(sessionId, episodeId, profileId, exp) {
  return crypto
    .createHmac('sha256', config.secret)
    .update(`${sessionId}:${episodeId}:${profileId}:${exp}`)
    .digest('base64url');
}

export function signMediaAccess({ sessionId, episodeId, profileId }) {
  const exp = Math.floor(Date.now() / 1000) + MEDIA_TOKEN_TTL;
  const token = `${exp}.${mediaSignature(sessionId, episodeId, profileId, exp)}`;
  return { token, expiresAt: exp, ttlSec: MEDIA_TOKEN_TTL };
}

export function verifyMediaAccess(token) {
  if (!token || typeof token !== 'string') return null;
  const dot = token.indexOf('.');
  if (dot < 1) return null;
  const exp = Number(token.slice(0, dot));
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return null;
  const expected = mediaSignature('', '', '', exp);
  // Signature is verified against the full context by the caller; this only validates shape.
  return { exp, expected };
}

export function signedMediaPath(sessionId, episodeId, profileId) {
  const { token } = signMediaAccess({ sessionId, episodeId, profileId });
  const base = config.publicBaseUrl || '';
  return `${base}/api/media/${encodeURIComponent(sessionId)}/${encodeURIComponent(episodeId)}?t=${encodeURIComponent(token)}`;
}

export function verifySessionMedia(token, sessionId, episodeId, profileId) {
  if (!token) return false;
  const dot = token.indexOf('.');
  if (dot < 1) return false;
  const exp = Number(token.slice(0, dot));
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return false;
  const actual = token.slice(dot + 1);
  const expected = mediaSignature(sessionId, episodeId, profileId, exp);
  const a = Buffer.from(actual);
  const b = Buffer.from(expected);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

export function safeMediaPath(relative) {
  if (!relative) return null;
  const normalized = String(relative).replace(/\\/g, '/').replace(/^\/+/, '');
  if (normalized.includes('..')) return null;
  const root = path.resolve(MEDIA_DIR);
  const full = path.resolve(root, normalized);
  if (!full.startsWith(root + path.sep)) return null;
  return full;
}

export function streamMedia(req, res, filePath) {
  if (!fs.existsSync(filePath)) {
    res.status(404).json({ error: 'MEDIA_NOT_FOUND', message: '媒体文件不存在' });
    return;
  }
  const stat = fs.statSync(filePath);
  const total = stat.size;
  const type = mimeFor(filePath);
  const range = req.headers.range;
  res.setHeader('Accept-Ranges', 'bytes');
  res.setHeader('Content-Type', type);
  res.setHeader('Cache-Control', 'private, max-age=300');
  if (!range) {
    res.setHeader('Content-Length', total);
    fs.createReadStream(filePath).pipe(res);
    return;
  }
  const m = /^bytes=(\d*)-(\d*)$/.exec(range);
  if (!m) {
    res.status(416).setHeader('Content-Range', `bytes */${total}`);
    res.end();
    return;
  }
  let start = m[1] === '' ? null : Number(m[1]);
  let end = m[2] === '' ? null : Number(m[2]);
  if (start === null && end === null) {
    res.status(416).setHeader('Content-Range', `bytes */${total}`);
    res.end();
    return;
  }
  if (start === null) {
    start = Math.max(0, total - end);
    end = total - 1;
  } else if (end === null || end >= total) {
    end = total - 1;
  }
  if (start > end || start >= total) {
    res.status(416).setHeader('Content-Range', `bytes */${total}`);
    res.end();
    return;
  }
  res.status(206);
  res.setHeader('Content-Range', `bytes ${start}-${end}/${total}`);
  res.setHeader('Content-Length', end - start + 1);
  fs.createReadStream(filePath, { start, end }).pipe(res);
}

export async function probeDuration(filePath, fallback = 0) {
  const ffprobe = process.env.FFPROBE_PATH || 'ffprobe';
  try {
    const { stdout } = await execFileAsync(
      ffprobe,
      ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', filePath],
      { timeout: 15000, windowsHide: true },
    );
    const duration = Number(String(stdout).trim());
    if (Number.isFinite(duration) && duration > 0) return Math.round(duration);
  } catch {
    // Fall through to the caller-provided value; the UI can also correct it after metadata loads.
  }
  return Math.max(0, Math.round(Number(fallback) || 0));
}

export function uploadTarget(originalName) {
  const ext = path.extname(originalName || '').toLowerCase() || '.bin';
  const safeExt = /^\.[a-z0-9]{1,8}$/.test(ext) ? ext : '.bin';
  const name = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${safeExt}`;
  fs.mkdirSync(UPLOAD_DIR, { recursive: true });
  return { name, fullPath: path.join(UPLOAD_DIR, name), relative: `uploads/${name}` };
}

export function removeUpload(relative) {
  const full = safeMediaPath(relative);
  if (full && full.startsWith(path.resolve(UPLOAD_DIR)) && fs.existsSync(full)) {
    try {
      fs.unlinkSync(full);
    } catch {
      // Best effort cleanup.
    }
  }
}
