/**
 * 阶段 5 · D1 双家长账号验收。
 *
 * 核心行为：
 *   1. 列表返回当前家庭的家长账号与 currentUserId
 *   2. 需要家长验证才能增删改
 *   3. 新建第二个家长后，新账号能独立登录，看到同一批档案
 *   4. 用户名重复 / 格式非法 / 密码太短 被拒
 *   5. 最多 4 个账号
 *   6. 不能删自己；不能删到只剩 0 个
 *   7. 能改昵称和密码，改完新密码生效
 *
 * 收尾会把自己创建的测试账号删干净，可重复跑。
 */
import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const BASE = 'http://127.0.0.1:3000';
let pass = 0;
let fail = 0;
const createdIds = [];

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

console.log('\n=== D1 双家长账号 ===\n');

const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const familyId = login.data.family.id;
check('登录成功', Boolean(token));

// 清理上次残留的测试账号
db.prepare("DELETE FROM users WHERE family_id = ? AND username LIKE 'test_dad%'").run(familyId);
db.prepare("DELETE FROM users WHERE family_id = ? AND username LIKE 'test_mom%'").run(familyId);

// --- 1. 无家长验证
const anonList = await call('/api/family/parents', { token });
check(
  '无家长验证不可查看',
  anonList.status === 403 && anonList.data?.error === 'PARENT_PIN_REQUIRED',
  `status=${anonList.status}`,
);

const anonCreate = await call('/api/family/parents', {
  method: 'POST',
  token,
  body: { username: 'test_dad', password: 'dad123456' },
});
check('无家长验证不可新建', anonCreate.status === 403, `status=${anonCreate.status}`);

// --- 2. 家长验证后查看列表
const pin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token,
  body: { pin: '1234' },
});
const parentToken = pin.data.parentToken || pin.data.token;
check('家长验证通过', Boolean(parentToken));

const list1 = await call('/api/family/parents', { token, parentToken });
check('列表接口可用', list1.status === 200, `status=${list1.status}`);
check('至少有一个家长', (list1.data.items || []).length >= 1, `${list1.data.items?.length} 个`);
check('返回 currentUserId', Boolean(list1.data.currentUserId), list1.data.currentUserId);
check('返回最大账号数', Number(list1.data.max) === 4, `max=${list1.data.max}`);
const beforeCount = list1.data.items.length;

// --- 3. 校验规则
const badName = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: 'ab', password: 'dad123456' },
});
check('用户名太短被拒', badName.status === 400, `status=${badName.status}`);

const badChars = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: '爸爸账号', password: 'dad123456' },
});
check('用户名非法字符被拒', badChars.status === 400, `status=${badChars.status}`);

const badPwd = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: 'test_dad', password: '123' },
});
check('密码太短被拒', badPwd.status === 400, `status=${badPwd.status}`);

const dup = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: 'parent', password: 'dad123456' },
});
check('用户名重复被拒', dup.status === 400, `status=${dup.status}`);

// --- 4. 正常新建
const created = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: 'test_dad', password: 'dad123456', displayName: '爸爸' },
});
check('新建家长成功', created.status === 201 && Boolean(created.data?.id), `status=${created.status}`);
if (created.data?.id) createdIds.push(created.data.id);
check('返回昵称', created.data?.displayName === '爸爸', created.data?.displayName);
check('角色为 parent', created.data?.role === 'parent');
check('不返回密码哈希', !JSON.stringify(created.data).includes('password'));

// --- 5. 新账号能独立登录，看到同一批档案
const dadLogin = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'test_dad', password: 'dad123456' },
});
check('新家长能登录', dadLogin.status === 200 && Boolean(dadLogin.data.token), `status=${dadLogin.status}`);
check(
  '新家长进入同一家庭',
  dadLogin.data.family?.id === familyId,
  `${dadLogin.data.family?.id}`,
);
check(
  '新家长看到同样多的档案',
  (dadLogin.data.profiles || []).length === (login.data.profiles || []).length,
  `${dadLogin.data.profiles?.length}`,
);

// 新账号也能通过家长 PIN 解锁
const dadPin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token: dadLogin.data.token,
  body: { pin: '1234' },
});
check('新家长能用家庭 PIN', dadPin.status === 200, `status=${dadPin.status}`);

// --- 6. 列表数量增加
const list2 = await call('/api/family/parents', { token, parentToken });
check('列表数量增加', list2.data.items.length === beforeCount + 1, `${beforeCount} -> ${list2.data.items.length}`);

// --- 7. 改昵称与密码
const dadId = created.data.id;
const patched = await call(`/api/family/parents/${dadId}`, {
  method: 'PATCH',
  token,
  parentToken,
  body: { displayName: '爸爸（新）' },
});
check('改昵称成功', patched.status === 200 && patched.data?.displayName === '爸爸（新）', patched.data?.displayName);

const pwdPatched = await call(`/api/family/parents/${dadId}`, {
  method: 'PATCH',
  token,
  parentToken,
  body: { password: 'newpass789' },
});
check('改密码成功', pwdPatched.status === 200, `status=${pwdPatched.status}`);

const oldPwd = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'test_dad', password: 'dad123456' },
});
check('旧密码失效', oldPwd.status === 401, `status=${oldPwd.status}`);

const newPwd = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'test_dad', password: 'newpass789' },
});
check('新密码生效', newPwd.status === 200, `status=${newPwd.status}`);

// --- 8. 不能删自己
const selfDelete = await call(`/api/family/parents/${list1.data.currentUserId}`, {
  method: 'DELETE',
  token,
  parentToken,
});
check('不能删除自己', selfDelete.status === 400, `status=${selfDelete.status}`);

// --- 9. 删除测试账号
const del = await call(`/api/family/parents/${dadId}`, {
  method: 'DELETE',
  token,
  parentToken,
});
check('删除家长成功', del.status === 200 && del.data?.deleted === true, `status=${del.status}`);

const afterDelete = await call('/api/family/parents', { token, parentToken });
check('删除后数量恢复', afterDelete.data.items.length === beforeCount, `${afterDelete.data.items.length}`);

const deadLogin = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'test_dad', password: 'newpass789' },
});
check('删除后无法登录', deadLogin.status === 401, `status=${deadLogin.status}`);

// --- 10. 上限 4 个
// 造到 4 个再试第 5 个
const made = [];
for (let i = 1; i <= 4; i++) {
  const r = await call('/api/family/parents', {
    method: 'POST',
    token,
    parentToken,
    body: { username: `test_mom${i}`, password: 'mom123456', displayName: `测试${i}` },
  });
  if (r.status === 201) {
    made.push(r.data.id);
    createdIds.push(r.data.id);
  }
}
const currentTotal = (await call('/api/family/parents', { token, parentToken })).data.items.length;
check('可建到上限', currentTotal === 4, `${currentTotal} 个`);

const over = await call('/api/family/parents', {
  method: 'POST',
  token,
  parentToken,
  body: { username: 'test_mom_extra', password: 'mom123456' },
});
check('超出上限被拒', over.status === 400, `status=${over.status}`);

// 收尾：删掉本次创建的所有账号
for (const id of createdIds) {
  await call(`/api/family/parents/${id}`, { method: 'DELETE', token, parentToken });
}
const finalList = await call('/api/family/parents', { token, parentToken });
check('收尾后恢复原状', finalList.data.items.length === beforeCount, `${finalList.data.items.length} 个`);

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
