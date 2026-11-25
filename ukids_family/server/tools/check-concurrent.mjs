/**
 * 阶段 5 · D8 并发播放上限验收。
 *
 * 核心行为：
 *   1. 默认上限 1：设备 A 在播时，设备 B 开播被 409 TOO_MANY_CONCURRENT
 *   2. 同一设备重开不算超限（deviceId 去重）
 *   3. 设备 A 结束后，设备 B 可以开播
 *   4. 心跳超时的会话不占名额
 *   5. 家长把上限调到 3 后，可以同时开 3 个
 *   6. 上限只接受 1-5，非法值被拒
 */
import { db, initializeDatabase } from '../src/db.js';
import { activeSessions, concurrentLimitFor, CONCURRENT_STALE_SEC } from '../src/learning.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('并发播放');

const BASE = 'http://127.0.0.1:3000';
let pass = 0;
let fail = 0;

function check(name, ok, detail = '') {
  if (ok) {
    pass++;
    console.log(`  ok   ${name}${detail ? ` — ${detail}` : ''}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ''}`);
  }
}

async function call(pathname, { method = 'GET', token, parentToken, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${pathname}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

const PROFILE = 'child_anan';

/** 实际家庭 ID（不是硬编码 1）。 */
function familyId() {
  const row = db.prepare('SELECT family_id FROM profiles WHERE id = ?').get(PROFILE);
  return row?.family_id || db.prepare('SELECT id FROM families LIMIT 1').get()?.id;
}

function resetSessions() {
  db.prepare('DELETE FROM play_sessions WHERE profile_id = ?').run(PROFILE);
}

function setLimit(n) {
  db.prepare(
    `INSERT INTO settings (family_id, key, value) VALUES (?, 'max_concurrent_play', ?)
     ON CONFLICT(family_id, key) DO UPDATE SET value = excluded.value`,
  ).run(familyId(), String(n));
}

console.log('\n=== D8 并发播放上限 ===\n');

// --- 登录 + 家长验证
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
check('登录成功', Boolean(token));

const pin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token,
  body: { pin: '1234' },
});
const parentToken = pin.data.parentToken || pin.data.token;

// --- 找一集可播
const list = await call(`/api/contents?profileId=${PROFILE}&type=video&limit=20`, { token });
const content = list.data.items.find((c) => c.episodeCount > 0);
const detail = await call(`/api/contents/${content.id}?profileId=${PROFILE}`, { token });
const episodes = detail.data.episodes || [];
const epA = episodes[0];
const epB = episodes[1] || episodes[0];
check('找到可播剧集', Boolean(epA), epA?.title);

// --- 1. 默认上限
resetSessions();
setLimit(1);
const limitDefault = concurrentLimitFor(familyId());
check('默认并发上限为 1', limitDefault === 1, `limit=${limitDefault}`);

// --- 2. 设备 A 开播
const a1 = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epA.id, deviceId: 'dev-A' },
});
check('设备 A 开播成功', a1.status === 200 && Boolean(a1.data.sessionId), `status=${a1.status}`);

// --- 3. 设备 B 开播被拒
const b1 = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epB.id, deviceId: 'dev-B' },
});
check(
  '设备 B 开播被拒',
  b1.status === 409 && b1.data?.error === 'TOO_MANY_CONCURRENT',
  `status=${b1.status} error=${b1.data?.error}`,
);
check('拒绝响应带上限', Number(b1.data?.limit) === 1, `limit=${b1.data?.limit}`);
check('拒绝响应带活跃会话', Array.isArray(b1.data?.sessions) && b1.data.sessions.length >= 1);

// --- 4. 同一设备重开不算超限
const a2 = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epB.id, deviceId: 'dev-A' },
});
check('同一设备重开不被拦', a2.status === 200 && Boolean(a2.data.sessionId), `status=${a2.status}`);

// --- 5. 心跳超时不占名额
resetSessions();
const a3 = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epA.id, deviceId: 'dev-A' },
});
const staleIso = new Date(Date.now() - (CONCURRENT_STALE_SEC + 60) * 1000).toISOString();
db.prepare('UPDATE play_sessions SET last_heartbeat_at = ? WHERE profile_id = ?').run(staleIso, PROFILE);
check('超时会话不计入活跃', activeSessions(PROFILE).length === 0, `${activeSessions(PROFILE).length} 个活跃`);

const b2 = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epB.id, deviceId: 'dev-B' },
});
check('超时后可开新会话', b2.status === 200, `status=${b2.status}`);

// --- 6. 上限调到 3
setLimit(3);
resetSessions();
check('上限生效为 3', concurrentLimitFor(familyId()) === 3);

const results = [];
for (const dev of ['dev-1', 'dev-2', 'dev-3']) {
  results.push(
    await call('/api/play/authorize', {
      method: 'POST',
      token,
      body: { profileId: PROFILE, episodeId: epA.id, deviceId: dev },
    }),
  );
}
check(
  '三台设备可同时播放',
  results.every((r) => r.status === 200),
  results.map((r) => r.status).join(','),
);

const fourth = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId: PROFILE, episodeId: epA.id, deviceId: 'dev-4' },
});
check('第四台被拒', fourth.status === 409, `status=${fourth.status}`);
check('拒绝时活跃数为 3', Number(fourth.data?.activeCount) === 3, `active=${fourth.data?.activeCount}`);

// --- 7. 非法上限值
const bad1 = await call('/api/settings', {
  method: 'PUT',
  token,
  parentToken,
  body: { settings: { max_concurrent_play: '0' } },
});
check('上限 0 被拒', bad1.status === 400, `status=${bad1.status}`);

const bad2 = await call('/api/settings', {
  method: 'PUT',
  token,
  parentToken,
  body: { settings: { max_concurrent_play: '9' } },
});
check('上限 9 被拒', bad2.status === 400, `status=${bad2.status}`);

const bad3 = await call('/api/settings', {
  method: 'PUT',
  token,
  parentToken,
  body: { settings: { max_concurrent_play: 'abc' } },
});
check('非数字上限被拒', bad3.status === 400, `status=${bad3.status}`);

const good = await call('/api/settings', {
  method: 'PUT',
  token,
  parentToken,
  body: { settings: { max_concurrent_play: '2' } },
});
check('合法上限被接受', good.status === 200, `status=${good.status}`);
check('上限已变为 2', concurrentLimitFor(familyId()) === 2, `limit=${concurrentLimitFor(familyId())}`);

// 收尾：恢复默认
setLimit(1);
resetSessions();

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
