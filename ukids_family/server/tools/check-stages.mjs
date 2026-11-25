/**
 * 今日环节开关验收。
 * 注意：本测试会自己清理计划与审计，保证可重复运行。
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：没有内容时排不出计划的四个环节
guardContent('今日环节');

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

/** 直接清库，避免上一个测试遗留计划的干扰。 */
function cleanPlans() {
  db.prepare('DELETE FROM daily_tasks').run();
  db.prepare('DELETE FROM daily_plans').run();
  db.prepare("DELETE FROM audit_log WHERE action = 'plan_regenerate'").run();
}

const login = await call('/api/auth/login', { method: 'POST', body: { username: 'parent', password: 'family123' } });
const token = login.data.token;
const profileId = login.data.profiles[0].id;
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const pt = pin.data.parentToken || pin.data.token;

console.log('\n== 今日环节开关 ==');

// 1) 只开「看」
cleanPlans();
const r1 = await call(`/api/profiles/${profileId}/settings`, {
  method: 'PUT', token, parentToken: pt,
  body: { settings: { daily_stages: JSON.stringify(['watch']) } },
});
check('保存 daily_stages', r1.status === 200, r1.data.settings?.daily_stages ?? '');

const home1 = await call(`/api/profiles/${profileId}/home`, { token });
const kinds1 = home1.data.plan.tasks.map((t) => t.taskKind);
check('只开看 → 不含 listen/word/speak',
  !kinds1.includes('listen') && !kinds1.includes('word') && !kinds1.includes('speak'),
  kinds1.join(','));
check('只开看 → 仍有 watch', kinds1.includes('watch'));

// 2) 全开
cleanPlans();
const r2 = await call(`/api/profiles/${profileId}/settings`, {
  method: 'PUT', token, parentToken: pt,
  body: { settings: { daily_stages: JSON.stringify(['watch', 'listen', 'word', 'speak']) } },
});
check('恢复全开', r2.status === 200, r2.data.settings?.daily_stages ?? '');

const home2 = await call(`/api/profiles/${profileId}/home`, { token });
const kinds2 = home2.data.plan.tasks.map((t) => t.taskKind);
check('全开 → 含四个环节',
  ['watch', 'listen', 'word', 'speak'].every((k) => kinds2.includes(k)),
  kinds2.join(','));
check('enabledStages 快照正确',
  Array.isArray(home2.data.plan.enabledStages) && home2.data.plan.enabledStages.length === 4,
  JSON.stringify(home2.data.plan.enabledStages));

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
