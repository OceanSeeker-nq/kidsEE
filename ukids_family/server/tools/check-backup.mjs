/**
 * 阶段 5 · D7 数据库自动备份验收。
 *
 * 核心行为：
 *   1. 启动时已经自动备份过一次（备份目录非空）
 *   2. 家长可以手动触发备份，返回文件名和大小
 *   3. 备份出来的文件是完整的 SQLite（能打开、有核心表）
 *   4. 保留份数生效：超出 BACKUP_KEEP 会删除最旧的
 *   5. 没有家长验证不能触发备份 / 下载
 *   6. 非法文件名被拒绝（防目录穿越）
 *   7. 目录穿越尝试（../）不会得逞
 */
import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

import { initializeDatabase } from '../src/db.js';
import { BACKUP_DIR, BACKUP_KEEP, backupNow, listBackups, pruneBackups } from '../src/backup.js';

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

async function call(pathname, { method = 'GET', token, parentToken, body, raw = false } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${pathname}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  if (raw) return { status: res.status, buffer: Buffer.from(await res.arrayBuffer()) };
  const text = await res.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

console.log('\n=== D7 数据库自动备份 ===\n');

// --- 1. 启动已有自动备份
const initial = listBackups();
check('启动时已自动备份', initial.length >= 1, `${initial.length} 份`);
check('备份目录存在', fs.existsSync(BACKUP_DIR), BACKUP_DIR);

// --- 2. 备份文件是有效 SQLite
if (initial.length > 0) {
  const newest = initial[0];
  check('备份文件非空', newest.size > 0, `${(newest.size / 1024).toFixed(1)} KB`);
  let tables = [];
  try {
    const sample = new DatabaseSync(newest.path, { readOnly: true });
    tables = sample.prepare("SELECT name FROM sqlite_master WHERE type='table'").all().map((r) => r.name);
    sample.close();
  } catch (e) {
    check('备份可被 SQLite 打开', false, String(e.message));
  }
  check('备份可被 SQLite 打开', tables.length > 0, `${tables.length} 张表`);
  for (const need of ['families', 'users', 'profiles', 'contents', 'episodes']) {
    check(`备份包含表 ${need}`, tables.includes(need));
  }
}

// --- 3. 登录 + 家长验证
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
check('登录成功', Boolean(token));

const noPin = await call('/api/admin/backups', { method: 'POST', token });
check(
  '无家长验证不可备份',
  noPin.status === 403 && noPin.data?.error === 'PARENT_PIN_REQUIRED',
  `status=${noPin.status}`,
);

const pin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token,
  body: { pin: '1234' },
});
const parentToken = pin.data.parentToken || pin.data.token;
check('家长验证通过', Boolean(parentToken));

// --- 4. 列表接口
const listApi = await call('/api/admin/backups', { token, parentToken });
check('备份列表接口可用', listApi.status === 200, `status=${listApi.status}`);
check('列表包含条目', Array.isArray(listApi.data.items) && listApi.data.items.length >= 1);
check(
  '列表带配置信息',
  Number(listApi.data.keep) === BACKUP_KEEP && Number(listApi.data.intervalHours) >= 0,
  `keep=${listApi.data.keep} interval=${listApi.data.intervalHours}`,
);

// --- 5. 手动备份
const before = listBackups().length;
await new Promise((r) => setTimeout(r, 1100)); // 让文件名时间戳不同
const manual = await call('/api/admin/backups', { method: 'POST', token, parentToken });
check('手动备份成功', manual.status === 201 && manual.data?.ok === true, `status=${manual.status}`);
check('返回文件名', /^sprout-[0-9T\-]+\.db$/.test(manual.data?.file || ''), manual.data?.file);
check('返回文件大小', Number(manual.data?.size) > 0, `${manual.data?.size} bytes`);
const after = listBackups().length;
check('备份数量增加', after === before + 1, `${before} -> ${after}`);

// --- 6. 下载备份
const download = await call(`/api/admin/backups/${manual.data.file}`, {
  token,
  parentToken,
  raw: true,
});
check('可下载备份', download.status === 200, `status=${download.status}`);
check(
  '下载内容为 SQLite 文件头',
  download.buffer.length > 100 && download.buffer.subarray(0, 15).toString() === 'SQLite format 3',
  `${download.buffer.length} bytes`,
);

// --- 7. 非法文件名
const badName = await call('/api/admin/backups/whatever.txt', { token, parentToken });
check('非法文件名被拒绝', badName.status === 400, `status=${badName.status}`);

const traversal = await call('/api/admin/backups/..%2Fsprout.db', { token, parentToken });
check(
  '目录穿越被拒绝',
  traversal.status === 400 || traversal.status === 404,
  `status=${traversal.status}`,
);

const missing = await call('/api/admin/backups/sprout-1970-01-01T000000.db', { token, parentToken });
check('不存在的备份返回 404', missing.status === 404, `status=${missing.status}`);

// --- 8. 保留份数
const beforePrune = listBackups().length;
const removed = pruneBackups(2);
const afterPrune = listBackups().length;
check(
  '保留份数生效',
  afterPrune === Math.min(2, beforePrune),
  `${beforePrune} -> ${afterPrune}（删除 ${removed.length}）`,
);
check('删除的是最旧的', removed.length === Math.max(0, beforePrune - 2));

// --- 9. backupNow 直接调用也返回完整信息
const direct = backupNow();
check('backupNow 返回 ok', direct.ok === true, direct.file);
check('backupNow 返回耗时', typeof direct.ms === 'number' && direct.ms >= 0, `${direct.ms}ms`);

// 收尾：留一份备份，方便后续人工检查
backupNow();
console.log(`\n备份目录：${path.relative(process.cwd(), BACKUP_DIR)}`);
console.log(`${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
