/**
 * 阶段 5 · D3 网络诊断验收。
 *
 * 核心行为：
 *   1. 接口需要登录
 *   2. 返回 ok / server / counts / checks 四段
 *   3. checks 覆盖数据库、媒体、上传、备份、客户端、存储、并发
 *   4. 数据库检查为 true
 *   5. 上传目录可写检查为 true
 *   6. 并发上限与设置一致
 *   7. counts 反映真实数据量
 *   8. 诊断接口不含任何隐私字段（用户名/密码/令牌）
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('网络诊断');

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

console.log('\n=== D3 网络诊断 ===\n');

// --- 1. 未登录被拒
const anon = await call('/api/diagnostics');
check('未登录被拒', anon.status === 401, `status=${anon.status}`);

// --- 2. 登录后调用
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
check('登录成功', Boolean(token));

const diag = await call('/api/diagnostics', { token });
check('诊断接口可用', diag.status === 200, `status=${diag.status}`);

// --- 3. 结构
const d = diag.data;
check('返回 ok 字段', typeof d.ok === 'boolean', `ok=${d.ok}`);
check('返回 server 段', d.server && typeof d.server === 'object');
check('返回 counts 段', d.counts && typeof d.counts === 'object');
check('返回 checks 数组', Array.isArray(d.checks) && d.checks.length >= 6, `${d.checks?.length} 项`);

// --- 4. server 段内容
check('server 带版本', typeof d.server?.version === 'string', d.server?.version);
check('server 带运行时长', typeof d.server?.uptimeSec === 'number', `${d.server?.uptimeSec}s`);
check('server 带时区', typeof d.server?.timezone === 'string', d.server?.timezone);

// --- 5. 关键检查项
const byKey = Object.fromEntries((d.checks || []).map((c) => [c.key, c]));
for (const key of ['database', 'media', 'uploads', 'backup', 'client', 'storage', 'concurrent']) {
  check(`包含检查项 ${key}`, Boolean(byKey[key]), byKey[key]?.detail);
}

check('数据库检查通过', byKey.database?.ok === true, byKey.database?.detail);
check('媒体目录检查通过', byKey.media?.ok === true, byKey.media?.detail);
check('上传目录可写', byKey.uploads?.ok === true, byKey.uploads?.detail);
check('备份检查通过', byKey.backup?.ok === true, byKey.backup?.detail);
check('存储模式检查通过', byKey.storage?.ok === true, byKey.storage?.detail);

// --- 6. 并发上限与数据库一致
const familyId = db.prepare('SELECT id FROM families LIMIT 1').get()?.id;
const limitRow = db
  .prepare("SELECT value FROM settings WHERE family_id = ? AND key = 'max_concurrent_play'")
  .get(familyId);
const expectedLimit = Number(limitRow?.value || 1);
check(
  '并发上限与设置一致',
  byKey.concurrent?.detail === `${expectedLimit} 台`,
  `接口=${byKey.concurrent?.detail} 期望=${expectedLimit} 台`,
);

// --- 7. counts 反映真实数据
const realProfiles = db
  .prepare('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0')
  .get(familyId).n;
const realContents = db
  .prepare("SELECT COUNT(*) AS n FROM contents WHERE family_id = ? AND status = 'active'")
  .get(familyId).n;
check('档案数与数据库一致', d.counts.profiles === realProfiles, `${d.counts.profiles}=${realProfiles}`);
check('内容数与数据库一致', d.counts.contents === realContents, `${d.counts.contents}=${realContents}`);
check('有活跃内容', d.counts.contents > 0, `${d.counts.contents} 个`);
check('有活跃节目', d.counts.episodes > 0, `${d.counts.episodes} 集`);

// --- 8. 不含隐私
const raw = diag.raw;
const leakKeywords = ['password_hash', 'pin_hash', 'scrypt$', 'access_token', 'parentToken'];
for (const kw of leakKeywords) {
  check(`不泄露 ${kw}`, !raw.includes(kw));
}

// --- 9. ok 与 checks 自洽
const allOk = d.checks.every((c) => c.ok);
check('ok 与各项自洽', d.ok === allOk, `ok=${d.ok} allOk=${allOk}`);

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
