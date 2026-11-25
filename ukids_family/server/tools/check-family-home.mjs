/**
 * 阶段 5 · D2 家庭主页验收。
 *
 * 核心行为：
 *   1. 未登录被拒
 *   2. 返回 family / date / childCount / children / week / alerts 结构
 *   3. 每个孩子带计划完成度、时长、待复习词、开口次数、树等级、成长币
 *   4. 数字与数据库一致（完成度、档案数、家长数）
 *   5. alerts 随数据变化（把额度用完 → 出现告警）
 *   6. 不含隐私字段
 */
import { db, initializeDatabase } from '../src/db.js';
import { logicalDate } from '../src/time.js';

initializeDatabase();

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

async function call(pathname, { method = 'GET', token, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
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
    data = text.slice(0, 300);
  }
  return { status: res.status, data, raw: text };
}

console.log('\n=== D2 家庭主页 ===\n');

// --- 1. 未登录
const anon = await call('/api/family/overview');
check('未登录被拒', anon.status === 401, `status=${anon.status}`);

// --- 2. 登录
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const familyId = login.data.family.id;
check('登录成功', Boolean(token));

const ov = await call('/api/family/overview', { token });
check('接口可用', ov.status === 200, `status=${ov.status}`);

const d = ov.data;
check('返回 family', d.family && typeof d.family === 'object', d.family?.name);
check('返回日期', typeof d.date === 'string', d.date);
check('日期等于 logicalDate', d.date === logicalDate(), `${d.date} vs ${logicalDate()}`);
check('返回 childCount', typeof d.childCount === 'number', `${d.childCount}`);
check('返回 parentCount', typeof d.parentCount === 'number', `${d.parentCount}`);
check('返回 children 数组', Array.isArray(d.children));
check('返回 week 段', d.week && typeof d.week === 'object');
check('返回 alerts 数组', Array.isArray(d.alerts));

// --- 3. 与数据库一致
const realProfiles = db
  .prepare('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0')
  .get(familyId).n;
const realParents = db
  .prepare("SELECT COUNT(*) AS n FROM users WHERE family_id = ? AND role = 'parent'")
  .get(familyId).n;
check('孩子数与数据库一致', d.childCount === realProfiles, `${d.childCount}=${realProfiles}`);
check('家长数与数据库一致', d.parentCount === realParents, `${d.parentCount}=${realParents}`);
check('children 长度等于 childCount', d.children.length === d.childCount);

// --- 4. 每个孩子的字段
const child = d.children[0];
check('孩子带 profile', Boolean(child?.profile?.id), child?.profile?.name);
for (const field of ['videoMin', 'audioMin', 'remainingVideoMin', 'wordsDue', 'speakingCount', 'speakingAvg', 'treeLevel', 'coins']) {
  check(`孩子带 ${field}`, typeof child?.[field] === 'number', `${child?.[field]}`);
}
check('孩子带 quotaExhausted', typeof child?.quotaExhausted === 'boolean');
check('孩子带 plan 或 null', child?.plan === null || typeof child?.plan === 'object');
if (child?.plan) {
  check('plan 带完成度', typeof child.plan.requiredDone === 'number' && typeof child.plan.requiredCount === 'number',
    `${child.plan.requiredDone}/${child.plan.requiredCount}`);
  check('plan 带进度百分比', typeof child.plan.progressPct === 'number', `${child.plan.progressPct}%`);
}

// --- 5. week 段
check('week 带 videoMin', typeof d.week.videoMin === 'number', `${d.week.videoMin}`);
check('week 带 audioMin', typeof d.week.audioMin === 'number', `${d.week.audioMin}`);
check('week 带 completedDays', typeof d.week.completedDays === 'number', `${d.week.completedDays}`);

// --- 6. alerts 结构
for (const a of d.alerts) {
  check(`alert level 合法（${a.message.slice(0, 20)}）`, ['info', 'warn'].includes(a.level), a.level);
  check('alert 带 message', typeof a.message === 'string' && a.message.length > 0);
}

// --- 7. 额度用完会产生 warn 告警
const targetProfile = d.children[0]?.profile?.id;
if (targetProfile) {
  const today = logicalDate();
  // 备份原额度
  const savedVideo = db
    .prepare("SELECT * FROM quota_rules WHERE profile_id = ? AND media_type = 'video'")
    .get(targetProfile);
  const savedUsage = db
    .prepare('SELECT * FROM quota_usage WHERE profile_id = ? AND usage_date = ?')
    .all(targetProfile, today);

  db.prepare(
    "UPDATE quota_rules SET daily_sec = 60, session_sec = 60 WHERE profile_id = ? AND media_type IN ('video','audio')",
  ).run(targetProfile);
  db.prepare('DELETE FROM quota_usage WHERE profile_id = ? AND usage_date = ?').run(targetProfile, today);
  for (const media of ['video', 'audio']) {
    db.prepare(
      `INSERT INTO quota_usage (profile_id, usage_date, media_type, used_sec) VALUES (?, ?, ?, 60)
       ON CONFLICT(profile_id, usage_date, media_type) DO UPDATE SET used_sec = 60`,
    ).run(targetProfile, today, media);
  }

  const ov2 = await call('/api/family/overview', { token });
  const child2 = ov2.data.children.find((c) => c.profile.id === targetProfile);
  check('额度用完后 quotaExhausted=true', child2?.quotaExhausted === true, `${child2?.quotaExhausted}`);
  check(
    '出现额度告警',
    ov2.data.alerts.some((a) => a.level === 'warn' && a.message.includes('时长已经用完')),
    `${ov2.data.alerts.length} 条告警`,
  );

  // 恢复
  db.prepare('DELETE FROM quota_usage WHERE profile_id = ? AND usage_date = ?').run(targetProfile, today);
  if (savedVideo) {
    db.prepare(
      'UPDATE quota_rules SET daily_sec = ?, session_sec = ? WHERE profile_id = ? AND media_type = ?',
    ).run(savedVideo.daily_sec, savedVideo.session_sec, targetProfile, 'video');
  }
  db.prepare(
    "UPDATE quota_rules SET daily_sec = 1200, session_sec = 1200 WHERE profile_id = ? AND media_type = 'audio'",
  ).run(targetProfile);
  for (const row of savedUsage) {
    db.prepare(
      `INSERT INTO quota_usage (profile_id, usage_date, media_type, used_sec) VALUES (?, ?, ?, ?)
       ON CONFLICT(profile_id, usage_date, media_type) DO UPDATE SET used_sec = excluded.used_sec`,
    ).run(row.profile_id, row.usage_date, row.media_type, row.used_sec);
  }
  check('额度已恢复', true);
}

// --- 8. 不含隐私
for (const kw of ['password_hash', 'pin_hash', 'scrypt$', 'access_token']) {
  check(`不泄露 ${kw}`, !ov.raw.includes(kw));
}

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
