import { guardContent } from './lib/guard-all.mjs';

guardContent('季切换');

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

// 找一条有多集的内容
const list = await call(`/api/contents?profileId=${profileId}&limit=50`, { token });
const target = list.data.items.find((c) => c.episodeCount >= 2);
check('找到多集内容', Boolean(target), target?.title);

if (target) {
  console.log('\n== 1. 无季时退化为「全季」 ==');
  const d0 = await call(`/api/contents/${target.id}?profileId=${profileId}`, { token });
  check('详情含 seasons', Array.isArray(d0.data.seasons), `${d0.data.seasons?.length} 个`);
  check('退化为单一全季', d0.data.seasons?.[0]?.id === null && d0.data.seasons?.[0]?.title === '全季',
    JSON.stringify(d0.data.seasons?.[0]?.title));
  check('全季集数正确', d0.data.seasons?.[0]?.episodeCount === d0.data.episodes.length,
    `${d0.data.seasons?.[0]?.episodeCount}/${d0.data.episodes.length}`);

  console.log('\n== 2. 创建两季 ==');
  const s1 = await call(`/api/admin/contents/${target.id}/seasons`, {
    method: 'POST', token, parentToken: pt, body: { title: '第一季', description: '开始' },
  });
  check('创建第一季', s1.status === 201, s1.data?.title);
  const s2 = await call(`/api/admin/contents/${target.id}/seasons`, {
    method: 'POST', token, parentToken: pt, body: { title: '第二季' },
  });
  check('创建第二季', s2.status === 201, s2.data?.title);
  check('季号自增', s2.data?.season_no === 2, String(s2.data?.season_no));

  console.log('\n== 3. 剧集归入季 ==');
  const eps = d0.data.episodes;
  const r1 = await call(`/api/admin/episodes/${eps[0].id}/season`, {
    method: 'PATCH', token, parentToken: pt, body: { seasonId: s1.data.id },
  });
  check('第 1 集归入第一季', r1.status === 200, r1.data?.seasonId);
  const r2 = await call(`/api/admin/episodes/${eps[1].id}/season`, {
    method: 'PATCH', token, parentToken: pt, body: { seasonId: s2.data.id },
  });
  check('第 2 集归入第二季', r2.status === 200);

  console.log('\n== 4. 详情返回季与集数 ==');
  const d1 = await call(`/api/contents/${target.id}?profileId=${profileId}`, { token });
  check('返回两季', d1.data.seasons?.length === 2, `${d1.data.seasons?.length}`);
  check('第一季 1 集', d1.data.seasons?.[0]?.episodeCount === 1, String(d1.data.seasons?.[0]?.episodeCount));
  check('剧集带 seasonId', Boolean(d1.data.episodes[0].seasonId));

  console.log('\n== 5. 改季名 / 删季 ==');
  const upd = await call(`/api/admin/seasons/${s1.data.id}`, {
    method: 'PATCH', token, parentToken: pt, body: { title: '第一季改名' },
  });
  check('改季名', upd.status === 200 && upd.data.title === '第一季改名', upd.data?.title);

  const del = await call(`/api/admin/seasons/${s2.data.id}`, { method: 'DELETE', token, parentToken: pt });
  check('删除第二季', del.status === 200);
  const d2 = await call(`/api/contents/${target.id}?profileId=${profileId}`, { token });
  check('删除后只剩一季', d2.data.seasons?.length === 1, `${d2.data.seasons?.length}`);
  check('被删季的剧集 seasonId 已置空',
    d2.data.episodes.find((e) => e.id === eps[1].id)?.seasonId === null);

  // 清理
  await call(`/api/admin/seasons/${s1.data.id}`, { method: 'DELETE', token, parentToken: pt });
  const d3 = await call(`/api/contents/${target.id}?profileId=${profileId}`, { token });
  check('清空后回到全季', d3.data.seasons?.[0]?.id === null, JSON.stringify(d3.data.seasons?.[0]?.title));
}

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
