/**
 * 「播完本集再锁」验收。
 *
 * 做法：直接把额度设成已用满（1 分钟额度 + 预置 60 秒用量），
 * 然后开一次播放 + 一次心跳，观察返回是硬锁还是软锁。
 * 这样不依赖多次心跳累积，结果稳定。
 */
import { db, initializeDatabase } from '../src/db.js';
import { logicalDate } from '../src/time.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('播完本集再锁');

const BASE = 'http://127.0.0.1:3000';
let pass = 0, fail = 0;
function check(n, ok, d = '') {
  ok ? (pass++, console.log(`  ok   ${n}${d ? ` — ${d}` : ''}`))
     : (fail++, console.log(`  FAIL ${n}${d ? ` — ${d}` : ''}`));
}
async function call(path, { method = 'GET', token, parentToken, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${path}`, { method, headers, body: body ? JSON.stringify(body) : undefined });
  const text = await res.text();
  let data; try { data = JSON.parse(text); } catch { data = text.slice(0, 200); }
  return { status: res.status, data };
}

const PROFILE = 'child_anan';

function resetUsage() {
  db.prepare('DELETE FROM quota_usage WHERE profile_id = ?').run(PROFILE);
  db.prepare('DELETE FROM play_sessions WHERE profile_id = ?').run(PROFILE);
}

function setRule(lockMode, dailySec = 60, sessionSec = 60) {
  db.prepare(
    "UPDATE quota_rules SET lock_mode = ?, daily_sec = ?, session_sec = ? WHERE profile_id = ? AND media_type = 'video'",
  ).run(lockMode, dailySec, sessionSec, PROFILE);
}

function chargeFullQuota() {
  // 必须用服务端的 logicalDate()，不能用 new Date().toISOString().slice(0,10)：
  // 后者是 UTC 日期，在北京时间 0-8 点时与 logicalDate() 差一天，
  // 写进去的额度对不上，测试会误报「额度没满」。
  const today = logicalDate();
  db.prepare(
    `INSERT INTO quota_usage (profile_id, usage_date, media_type, used_sec) VALUES (?, ?, 'video', 60)
     ON CONFLICT(profile_id, usage_date, media_type) DO UPDATE SET used_sec = 60`,
  ).run(PROFILE, today);
}

const login = await call('/api/auth/login', { method: 'POST', body: { username: 'parent', password: 'family123' } });
const token = login.data.token;
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const pt = pin.data.parentToken || pin.data.token;
console.log(`\n孩子: ${PROFILE}\n`);

const list = await call(`/api/contents?profileId=${PROFILE}&type=video&limit=20`, { token });
const content = list.data.items.find((c) => c.episodeCount > 0);
const detail = await call(`/api/contents/${content.id}?profileId=${PROFILE}`, { token });
const ep = detail.data.episodes[0];
check('找到可播剧集', Boolean(ep), ep?.title);

async function authorizeAndBeat() {
  resetUsage();
  chargeFullQuota();
  const auth = await call('/api/play/authorize', {
    method: 'POST', token, body: { profileId: PROFILE, episodeId: ep.id },
  });
  // 额度已满时授权本身可能直接拒绝，这属于「硬锁」的合法表现
  if (auth.status !== 200 || auth.data?.error) {
    return { authorizeBlocked: true, auth };
  }
  const sid = auth.data?.sessionId || auth.data?.session?.id;
  const hb = await call(`/api/play/${sid}/heartbeat`, {
    method: 'POST', token,
    body: { profileId: PROFILE, seq: 1, playedSec: 10, positionSec: 10, state: 'playing' },
  });
  return { authorizeBlocked: false, auth: auth.data, hb: hb.data };
}

console.log('== 1. hard：额度用完直接锁 ==');
setRule('hard');
const hard = await authorizeAndBeat();
const hardLocked = hard.authorizeBlocked || hard.hb?.locked === true;
check('hard 模式会锁', hardLocked,
  hard.authorizeBlocked ? '授权即拒绝' : `locked=${hard.hb?.locked}`);
check('hard 无软锁标记', hard.hb?.softLock !== true);

console.log('\n== 2. finish_episode：播完本集再锁 ==');
setRule('finish_episode');
const soft = await authorizeAndBeat();
check('授权不被直接拒绝', soft.authorizeBlocked === false,
  soft.authorizeBlocked ? JSON.stringify(soft.auth.data).slice(0, 80) : '');
check('心跳不阻止播放', soft.hb?.locked === false, `locked=${soft.hb?.locked}`);
check('返回 softLock', soft.hb?.softLock === true);
check('返回 lockAfterEpisode', soft.hb?.lockAfterEpisode === true);
check('带提示文案', Boolean(soft.hb?.message), soft.hb?.message);

// 复原
resetUsage();
setRule('hard', 1800, 900);
db.prepare("DELETE FROM audit_log WHERE action = 'quota_update'").run();

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
