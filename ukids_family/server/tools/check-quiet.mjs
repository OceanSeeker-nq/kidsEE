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
console.log(`\n家长令牌: ${pt ? 'OK' : 'FAILED'} (status=${pin.status})\n`);

console.log('== 工作日/周末两套禁播 ==');
const save = await call(`/api/profiles/${profileId}/quota`, {
  method: 'PUT', token, parentToken: pt,
  body: {
    video: {
      weekdayQuietStart: '21:00', weekdayQuietEnd: '06:30',
      weekendQuietStart: '22:30', weekendQuietEnd: '07:30',
    },
  },
});
check('保存两套时段', save.status === 200, save.status !== 200 ? JSON.stringify(save.data).slice(0, 150) : '');

const q = await call(`/api/profiles/${profileId}/quota`, { token });
const v = q.data.video;
check('工作日时段已存', v.weekdayQuietStart === '21:00' && v.weekdayQuietEnd === '06:30',
  `${v.weekdayQuietStart}-${v.weekdayQuietEnd}`);
check('周末时段已存', v.weekendQuietStart === '22:30' && v.weekendQuietEnd === '07:30',
  `${v.weekendQuietStart}-${v.weekendQuietEnd}`);
check('当前生效时段已选择', typeof v.quietStart === 'string', `${v.quietStart}-${v.quietEnd} (weekend=${v.isWeekend})`);
check('lockMode 有值', ['hard', 'finish_episode'].includes(v.lockMode), v.lockMode);

const save2 = await call(`/api/profiles/${profileId}/quota`, {
  method: 'PUT', token, parentToken: pt,
  body: { video: { lockMode: 'finish_episode' } },
});
check('保存 lockMode', save2.status === 200, save2.data.video?.lockMode);

// 复原
await call(`/api/profiles/${profileId}/quota`, {
  method: 'PUT', token, parentToken: pt,
  body: { video: { lockMode: 'hard', weekdayQuietStart: '', weekdayQuietEnd: '', weekendQuietStart: '', weekendQuietEnd: '' } },
});

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
