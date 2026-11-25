import { guardContent } from './lib/guard-all.mjs';

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('主题合集');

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

const login = await call('/api/auth/login', { method: 'POST', body: { username: 'parent', password: 'family123' } });
const token = login.data.token;
const profileId = login.data.profiles[0].id;
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const pt = pin.data.parentToken || pin.data.token;
console.log('');

const contents = await call(`/api/contents?profileId=${profileId}&limit=50`, { token });
const items = contents.data.items || [];
check('有可用内容', items.length >= 2, `${items.length} 条`);

console.log('\n== 1. 创建主题合集 ==');
const created = await call('/api/admin/collections', {
  method: 'POST', token, parentToken: pt,
  body: { title: '睡前故事集', subtitle: '安静下来', description: '睡前看的短片', icon: '🌙' },
});
check('创建成功', created.status === 201, created.data?.title);
const colId = created.data?.id;

const noTitle = await call('/api/admin/collections', { method: 'POST', token, parentToken: pt, body: {} });
check('空标题被拒', noTitle.status === 400);

console.log('\n== 2. 加入内容 ==');
const a1 = await call(`/api/admin/collections/${colId}/items`, {
  method: 'POST', token, parentToken: pt, body: { contentId: items[0].id },
});
check('加入第一条内容', a1.status === 201, a1.data?.id);
const a2 = await call(`/api/admin/collections/${colId}/items`, {
  method: 'POST', token, parentToken: pt, body: { contentId: items[1].id },
});
check('加入第二条内容', a2.status === 201);

const dup = await call(`/api/admin/collections/${colId}/items`, {
  method: 'POST', token, parentToken: pt, body: { contentId: items[0].id },
});
check('重复加入被拒', dup.status === 400, dup.data?.message);

const bad = await call(`/api/admin/collections/${colId}/items`, {
  method: 'POST', token, parentToken: pt, body: {},
});
check('缺参数被拒', bad.status === 400);

console.log('\n== 3. 孩子端可读 ==');
const childList = await call(`/api/collections?profileId=${profileId}`, { token });
check('合集列表可读', childList.status === 200, `${childList.data.items?.length} 个`);
const mine = childList.data.items?.find((c) => c.id === colId);
check('列表包含新建合集', Boolean(mine), mine?.title);
check('条目数正确', mine?.itemCount === 2, String(mine?.itemCount));

const detail = await call(`/api/collections/${colId}?profileId=${profileId}`, { token });
check('详情可读', detail.status === 200);
check('详情含条目', detail.data.items?.length === 2, `${detail.data.items?.length}`);
check('条目有标题与封面', Boolean(detail.data.items?.[0]?.title));

console.log('\n== 4. 排序 ==');
const ids = detail.data.items.map((i) => i.itemId);
const reorder = await call(`/api/admin/collections/${colId}/order`, {
  method: 'PUT', token, parentToken: pt, body: { itemIds: [ids[1], ids[0]] },
});
check('重排成功', reorder.status === 200);
const after = await call(`/api/collections/${colId}?profileId=${profileId}`, { token });
check('顺序已变', after.data.items[0].itemId === ids[1]);

console.log('\n== 5. 权限过滤 ==');
const restrict = await call(`/api/profiles/${profileId}/restrictions`, {
  method: 'POST', token, parentToken: pt, body: { contentId: items[0].id, reason: '测试' },
});
check('添加禁看', restrict.status === 201 || restrict.status === 200, String(restrict.status));
const filtered = await call(`/api/collections/${colId}?profileId=${profileId}`, { token });
check('禁看内容从合集消失', filtered.data.items?.length === 1, `${filtered.data.items?.length}`);
await call(`/api/profiles/${profileId}/restrictions/${items[0].id}`, { method: 'DELETE', token, parentToken: pt });

console.log('\n== 6. 移除与归档 ==');
const rm = await call(`/api/admin/collections/${colId}/items/${ids[0]}`, {
  method: 'DELETE', token, parentToken: pt,
});
check('移除条目', rm.status === 200);
const arch = await call(`/api/admin/collections/${colId}`, { method: 'DELETE', token, parentToken: pt });
check('归档合集', arch.status === 200);
const afterArchive = await call(`/api/collections?profileId=${profileId}`, { token });
check('归档后孩子端不可见', !afterArchive.data.items?.some((c) => c.id === colId));

// 彻底清掉测试数据
const { db, initializeDatabase } = await import('../src/db.js');
initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('主题合集');

db.prepare('DELETE FROM collection_items WHERE collection_id = ?').run(colId);
db.prepare('DELETE FROM collections WHERE id = ?').run(colId);
console.log('\n  (测试数据已清理)');

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
