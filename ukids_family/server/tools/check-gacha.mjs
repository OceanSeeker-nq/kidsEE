/**
 * 阶段 3 补充验收：扭蛋机 + 装饰系统
 */
import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const BASE = 'http://127.0.0.1:3000';
let pass = 0;
let fail = 0;
function check(n, ok, d = '') {
  ok
    ? (pass++, console.log(`  ok   ${n}${d ? ` — ${d}` : ''}`))
    : (fail++, console.log(`  FAIL ${n}${d ? ` — ${d}` : ''}`));
}
async function call(path, { method = 'GET', token, parentToken, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${path}`, {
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

const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const profileId = login.data.profiles[1]?.id || login.data.profiles[0].id;
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const pt = pin.data.parentToken || pin.data.token;
console.log(`\n孩子: ${profileId}\n`);

// 清干净
db.prepare('DELETE FROM gacha_pulls WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM profile_decorations WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM growth_house WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM coin_ledger WHERE profile_id = ?').run(profileId);

console.log('== 1. 装饰池 ==');
const list0 = await call(`/api/profiles/${profileId}/decorations`, { token });
check('装饰列表可读', list0.status === 200, `${list0.data.items?.length} 个`);
check('有 7 个默认装饰', list0.data.items?.length === 7, String(list0.data.items?.length));
check('初始都没拥有', list0.data.items?.every((d) => !d.owned));
check('初始没装备', list0.data.equipped == null);
check('权重总和合理', list0.data.items.reduce((s, d) => s + d.weight, 0) === 1000,
  String(list0.data.items.reduce((s, d) => s + d.weight, 0)));

console.log('\n== 2. 币不够时拒绝 ==');
const house0 = await call(`/api/profiles/${profileId}/house`, { token });
check('初始 0 币', house0.data.coins === 0, String(house0.data.coins));
const pull0 = await call(`/api/profiles/${profileId}/gacha/pull`, { method: 'POST', token, body: {} });
check('没币不能抽', pull0.status === 400, pull0.data?.error);
check('提示还差多少', pull0.data?.message?.includes('还差'), pull0.data?.message);

console.log('\n== 3. 加币后抽取 ==');
// 直接给币（模拟学习获得）。house 可能已由上一步接口自动创建。
db.prepare(
  `INSERT INTO growth_house (profile_id, tree_level, tree_exp, coins, decoration, updated_at)
   VALUES (?, 1, 0, 100, '', datetime('now'))
   ON CONFLICT(profile_id) DO UPDATE SET coins = 100, decoration = '', updated_at = datetime('now')`,
).run(profileId);

const pull1 = await call(`/api/profiles/${profileId}/gacha/pull`, { method: 'POST', token, body: {} });
check('抽取成功', pull1.status === 200, pull1.data?.decoration?.name);
check('抽到的是新装饰', pull1.data?.isNew === true);
check('扣除 10 币', pull1.data?.netCost === 10, String(pull1.data?.netCost));
check('余额减少', pull1.data?.coinsAfter === 90, String(pull1.data?.coinsAfter));

console.log('\n== 4. 重复抽到返币 ==');
// 抽 30 次，一定会重复
let dupFound = false;
let lastCoins = 90;
for (let i = 0; i < 30; i++) {
  const r = await call(`/api/profiles/${profileId}/gacha/pull`, { method: 'POST', token, body: {} });
  if (r.status !== 200) break;
  if (r.data.isNew === false) {
    dupFound = true;
    check('重复时返币 5', r.data.refund === 5, `refund=${r.data.refund}`);
    check('重复净扣 5', r.data.netCost === 5, `net=${r.data.netCost}`);
    break;
  }
  lastCoins = r.data.coinsAfter;
}
check('能抽到重复装饰', dupFound);

console.log('\n== 5. 拥有状态 ==');
const list1 = await call(`/api/profiles/${profileId}/decorations`, { token });
const ownedCount = list1.data.items.filter((d) => d.owned).length;
check('有已拥有的装饰', ownedCount > 0, `${ownedCount} 个`);
check('最近抽取有记录', list1.data.recent?.length > 0, `${list1.data.recent?.length} 条`);

console.log('\n== 6. 装备装饰 ==');
const firstOwned = list1.data.items.find((d) => d.owned);
const equip = await call(`/api/profiles/${profileId}/decorations/equip`, {
  method: 'PUT',
  token,
  body: { code: firstOwned.code },
});
check('装备成功', equip.status === 200, equip.data?.equipped?.name);

const list2 = await call(`/api/profiles/${profileId}/decorations`, { token });
check('列表标记为已装备', list2.data.items.find((d) => d.code === firstOwned.code)?.equipped === true);
check('equipped 字段正确', list2.data.equipped?.code === firstOwned.code);

console.log('\n== 7. 不能装备没拥有的 ==');
const notOwned = list1.data.items.find((d) => !d.owned);
if (notOwned) {
  const bad = await call(`/api/profiles/${profileId}/decorations/equip`, {
    method: 'PUT',
    token,
    body: { code: notOwned.code },
  });
  check('未拥有的不能装备', bad.status === 400, bad.data?.error);
}

console.log('\n== 8. 取消装备 ==');
const unequip = await call(`/api/profiles/${profileId}/decorations/equip`, {
  method: 'PUT',
  token,
  body: { code: '' },
});
check('可以取消装备', unequip.status === 200 && unequip.data.equipped == null);

console.log('\n== 9. 管理端装饰 ==');
const adminList = await call('/api/admin/decorations', { token, parentToken: pt });
check('管理端列表', adminList.status === 200, `${adminList.data.items?.length} 个`);

const created = await call('/api/admin/decorations', {
  method: 'POST',
  token,
  parentToken: pt,
  body: { name: '测试装饰', code: 'test_deco', emoji: '🧪', rarity: 'rare', costCoins: 15, weight: 10 },
});
check('创建装饰', created.status === 201, created.data?.name);

const noName = await call('/api/admin/decorations', {
  method: 'POST',
  token,
  parentToken: pt,
  body: {},
});
check('空名称被拒', noName.status === 400);

// 清理
db.prepare("DELETE FROM decorations WHERE code = 'test_deco'").run();
db.prepare('DELETE FROM gacha_pulls WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM profile_decorations WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM growth_house WHERE profile_id = ?').run(profileId);
console.log('\n  (测试数据已清理)');

console.log(`\n${'='.repeat(50)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
