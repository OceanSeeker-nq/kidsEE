import crypto from 'node:crypto';
import { config } from './config.js';
import { db } from './db.js';

const TOKEN_TTL_SEC = 60 * 60 * 24 * 30;
const PARENT_TTL_SEC = 60 * 30;

/** 取家庭的当前令牌版本号；家庭不存在时返回 0。 */
export function tokenVersionOf(familyId) {
  if (!familyId) return 0;
  try {
    const row = db.prepare('SELECT token_version FROM families WHERE id = ?').get(familyId);
    return Number(row?.token_version || 0);
  } catch {
    return 0;
  }
}

export function hashSecret(value, length = 64) {
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(String(value), salt, length).toString('hex');
  return `scrypt$${salt}$${hash}`;
}

export function verifySecret(value, stored) {
  if (!stored || typeof stored !== 'string') return false;
  const [kind, salt, expected] = stored.split('$');
  if (kind !== 'scrypt' || !salt || !expected) return false;
  const actual = crypto.scryptSync(String(value), salt, expected.length / 2).toString('hex');
  const a = Buffer.from(actual, 'hex');
  const b = Buffer.from(expected, 'hex');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

function b64(obj) {
  return Buffer.from(JSON.stringify(obj)).toString('base64url');
}

function sign(payload) {
  return crypto.createHmac('sha256', config.secret).update(payload).digest('base64url');
}

export function issueToken(user, family) {
  const now = Math.floor(Date.now() / 1000);
  const payload = b64({
    typ: 'access',
    uid: user.id,
    fid: family.id,
    role: user.role,
    // 令牌版本号：家庭递增后此前的令牌全部失效
    tv: tokenVersionOf(family.id),
    iat: now,
    exp: now + TOKEN_TTL_SEC,
  });
  return `${payload}.${sign(payload)}`;
}

export function issueParentToken(familyId) {
  const now = Math.floor(Date.now() / 1000);
  const payload = b64({ typ: 'parent', fid: familyId, iat: now, exp: now + PARENT_TTL_SEC });
  return `${payload}.${sign(payload)}`;
}

export function verifyToken(token, expectedType = 'access') {
  if (!token || typeof token !== 'string') return null;
  const dot = token.lastIndexOf('.');
  if (dot <= 0) return null;
  const payload = token.slice(0, dot);
  const signature = token.slice(dot + 1);
  const expected = sign(payload);
  const a = Buffer.from(signature);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  try {
    const data = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'));
    if (data.exp < Math.floor(Date.now() / 1000)) return null;
    if (expectedType && data.typ !== expectedType) return null;
    return data;
  } catch {
    return null;
  }
}

export function bearer(req) {
  const header = req.headers.authorization || '';
  if (!header.startsWith('Bearer ')) return '';
  return header.slice(7).trim();
}

export function authRequired(req, res, next) {
  const data = verifyToken(bearer(req), 'access');
  if (!data) return res.status(401).json({ error: 'UNAUTHORIZED', message: '请先登录' });
  // 令牌版本校验：老版本令牌（含没有 tv 字段的）一律失效
  const current = tokenVersionOf(data.fid);
  if (Number(data.tv || 0) !== current) {
    return res.status(401).json({
      error: 'TOKEN_REVOKED',
      message: '登录已失效，请重新登录',
    });
  }
  req.auth = data;
  next();
}

export function parentRequired(req, res, next) {
  const header = req.headers['x-parent-token'];
  const data = verifyToken(header, 'parent');
  if (!data || data.fid !== req.auth?.fid) {
    return res.status(403).json({ error: 'PARENT_PIN_REQUIRED', message: '需要家长验证' });
  }
  req.parent = { fid: data.fid, via: 'pin' };
  next();
}
