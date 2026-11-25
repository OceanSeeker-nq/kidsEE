/**
 * 阶段 5 · D6 令牌撤销验收。
 *
 * 核心行为：
 *   1. 登录拿到 access 令牌，能正常访问 /api/auth/me
 *   2. 家长验证后调 POST /api/family/revoke-tokens
 *   3. 旧令牌立即返回 401 / TOKEN_REVOKED
 *   4. 重新登录拿到的新令牌可以正常用
 *   5. 没有家长令牌时不能撤销（403）
 *   6. 家庭版本号只增不减
 */
import { initializeDatabase } from '../src/db.js';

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

async function login() {
  return call('/api/auth/login', {
    method: 'POST',
    body: { username: 'parent', password: 'family123' },
  });
}

console.log('\n=== D6 令牌撤销 ===\n');

// --- 1. 登录拿到令牌
const first = await login();
check('登录成功', first.status === 200 && Boolean(first.data.token));
const token1 = first.data.token;

const me1 = await call('/api/auth/me', { token: token1 });
check('新令牌可访问 /auth/me', me1.status === 200, `status=${me1.status}`);

// --- 2. 读取当前版本号
const v0 = await call('/api/family/token-version', { token: token1 });
check('能读令牌版本', v0.status === 200);
const versionBefore = Number(v0.data.tokenVersion || 0);
check(
  '当前令牌的 tv 不小于家庭版本',
  Number(v0.data.tokenVersionOfCurrent || 0) >= versionBefore,
  `family=${versionBefore} token=${v0.data.tokenVersionOfCurrent}`,
);

// --- 3. 没有家长验证不能撤销
const noPin = await call('/api/family/revoke-tokens', { method: 'POST', token: token1 });
check(
  '无家长验证不可撤销',
  noPin.status === 403 && noPin.data?.error === 'PARENT_PIN_REQUIRED',
  `status=${noPin.status} error=${noPin.data?.error}`,
);

// --- 4. 家长验证后撤销
const pin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token: token1,
  body: { pin: '1234' },
});
const parentToken = pin.data.parentToken || pin.data.token;
check('家长验证通过', Boolean(parentToken));

const revoke = await call('/api/family/revoke-tokens', {
  method: 'POST',
  token: token1,
  parentToken,
});
check('撤销请求成功', revoke.status === 200 && revoke.data?.ok === true, `status=${revoke.status}`);
const versionAfter = Number(revoke.data?.tokenVersion || 0);
check('版本号递增', versionAfter === versionBefore + 1, `${versionBefore} -> ${versionAfter}`);

// --- 5. 旧令牌立即失效
const meOld = await call('/api/auth/me', { token: token1 });
check(
  '旧令牌被拒绝',
  meOld.status === 401 && meOld.data?.error === 'TOKEN_REVOKED',
  `status=${meOld.status} error=${meOld.data?.error}`,
);

// 业务接口也应当拒绝，而不只是 /auth/me
const profilesOld = await call('/api/profiles', { token: token1 });
check(
  '旧令牌访问业务接口也被拒绝',
  profilesOld.status === 401,
  `status=${profilesOld.status}`,
);

// --- 6. 重新登录拿到新令牌，可以正常使用
const second = await login();
check('重新登录成功', second.status === 200 && Boolean(second.data.token));
const token2 = second.data.token;
check('新旧令牌不同', token1 !== token2);

const meNew = await call('/api/auth/me', { token: token2 });
check('新令牌可访问 /auth/me', meNew.status === 200, `status=${meNew.status}`);

const profilesNew = await call('/api/profiles', { token: token2 });
check('新令牌可访问业务接口', profilesNew.status === 200, `status=${profilesNew.status}`);

// --- 7. 版本号只增不减
const v2 = await call('/api/family/token-version', { token: token2 });
check(
  '版本号保持递增后的值',
  Number(v2.data.tokenVersion) === versionAfter,
  `family=${v2.data.tokenVersion}`,
);

// --- 8. 连续撤销两次，版本继续递增
const pin2 = await call('/api/auth/parent-pin', {
  method: 'POST',
  token: token2,
  body: { pin: '1234' },
});
const revoke2 = await call('/api/family/revoke-tokens', {
  method: 'POST',
  token: token2,
  parentToken: pin2.data.parentToken || pin2.data.token,
});
check(
  '二次撤销版本继续递增',
  revoke2.status === 200 && Number(revoke2.data.tokenVersion) > versionAfter,
  `${versionAfter} -> ${revoke2.data?.tokenVersion}`,
);

const meAfterTwice = await call('/api/auth/me', { token: token2 });
check(
  '二次撤销后旧令牌也失效',
  meAfterTwice.status === 401 && meAfterTwice.data?.error === 'TOKEN_REVOKED',
  `status=${meAfterTwice.status}`,
);

// 收尾：登录一次保证后续脚本能正常跑
const final = await login();
check('收尾登录成功', final.status === 200 && Boolean(final.data.token));

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
