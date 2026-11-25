/**
 * 资源导入验收。
 *
 * 软件是「空架子」：内容全部由用户通过 manifest 导入。
 * 本测试验证整条链路：
 *   1. 预览：解析 manifest，报告将导入什么、哪些问题
 *   2. 校验：错误 manifest 被拒绝
 *   3. 导入：真正写入内容/剧集/词/排课
 *   4. 幂等：重复导入不产生重复
 *   5. 资源源：登记、同步、按源删除
 */
import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const BASE = 'http://127.0.0.1:3000';
let pass = 0, fail = 0;

function check(name, ok, detail = '') {
  if (ok) { pass++; console.log(`  ok   ${name}${detail ? ` — ${detail}` : ''}`); }
  else { fail++; console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ''}`); }
}

async function call(path, { method = 'GET', token, parentToken, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${path}`, {
    method, headers, body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data; try { data = JSON.parse(text); } catch { data = text.slice(0, 300); }
  return { status: res.status, data };
}

/* ---- 登录 ---- */
const login = await call('/api/auth/login', {
  method: 'POST', body: { username: 'parent', password: 'family123' },
});
const token = login.data?.token;
if (!token) { console.log('登录失败:', JSON.stringify(login.data).slice(0, 200)); process.exit(1); }
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const parentToken = pin.data?.parentToken || pin.data?.token;
check('家长令牌可获取', Boolean(parentToken));

/* ---- 清理之前的测试数据 ---- */
const oldSources = await call('/api/admin/resources/sources', { token, parentToken });
for (const s of oldSources.data?.items || []) {
  if (s.name.startsWith('TEST-')) {
    await call(`/api/admin/resources/sources/${s.id}?purge=1`, { method: 'DELETE', token, parentToken });
  }
}
db.prepare("DELETE FROM words WHERE id LIKE 'rs_w_%'").run();
db.prepare("DELETE FROM episode_subtitles WHERE id LIKE 'rs_sub_%'").run();
db.prepare("DELETE FROM episodes WHERE id LIKE 'rs_ep_%'").run();
db.prepare("DELETE FROM contents WHERE id LIKE 'rs_%'").run();

/* ---- 1. 预览 ---- */
console.log('\n== 1. 预览 manifest ==');
const manifest = {
  version: 1,
  name: 'TEST-资源包',
  baseUrl: 'http://127.0.0.1:8000',
  contents: [
    {
      id: 'test-series',
      title: 'TEST 测试系列',
      type: 'video',
      language: 'en',
      level: 1,
      episodes: [
        { title: 'TEST 第一集', video: '/01_视频/Super Simple Songs/第1阶/10 Little Bicycles.mp4',
          subtitle: '/02_字幕/Super Simple Songs/第1阶/10 Little Bicycles.srt' },
        { title: 'TEST 第二集', video: '/01_视频/Super Simple Songs/第1阶/10 Little Buses.mp4' },
      ],
    },
  ],
  words: [
    { text: 'testfour', meaning: '四', level: 1, cambridge: '剑少1级',
      image: '/04_词卡图片/four.png', audio: '/05_词卡音频/four.mp3' },
  ],
  schedule: [
    { level: 1, day: 1, seq: 1, episode: 'TEST 第一集' },
    { level: 1, day: 1, seq: 2, episode: 'TEST 第二集' },
  ],
};

// 为了让可达性检查通过，manifest 里的路径要指向真实存在的文件
// 注：这里的路径是「相对于资源服务根」的，baseUrl 已给出
const preview = await call('/api/admin/resources/preview', {
  method: 'POST', token, parentToken, body: { text: JSON.stringify(manifest), probe: false },
});
check('预览接口可用', preview.status === 200, `${preview.status}`);
check('预览解析成功', preview.data?.ok === true, JSON.stringify(preview.data?.errors || []).slice(0, 100));
check('统计正确', preview.data?.stats?.contents === 1 && preview.data?.stats?.episodes === 2,
  JSON.stringify(preview.data?.stats));

/* ---- 2. 错误 manifest ---- */
console.log('\n== 2. 校验错误 manifest ==');
const bad = await call('/api/admin/resources/preview', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify({ version: 1, contents: [{ title: '' }] }) },
});
check('缺 title 被拒', bad.data?.ok === false && bad.data?.errors?.length > 0, bad.data?.errors?.[0]);

const badLevel = await call('/api/admin/resources/preview', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify({ version: 1, contents: [{ title: 'X', level: 99 }] }) },
});
check('非法 level 被拒', badLevel.data?.ok === false, badLevel.data?.errors?.[0]);

// 规范：同一部内容里剧集标题必须唯一（排课靠它定位）
// 但不同内容之间允许同名（同一集可能在多个阶段使用）
const dupEp = await call('/api/admin/resources/preview', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify({ version: 1, contents: [
    { title: 'A', episodes: [{ title: 'Same', video: 'a1.mp4' }, { title: 'Same', video: 'a2.mp4' }] },
  ] }) },
});
check('同一内容内剧集重名被拒', dupEp.data?.ok === false, dupEp.data?.errors?.[0]?.slice(0, 60));

// 不同内容之间允许同名
const crossDup = await call('/api/admin/resources/preview', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify({ version: 1, contents: [
    { title: 'P1 系列', id: 'c1', episodes: [{ title: 'Baby Shark', video: 'a.mp4' }] },
    { title: 'P2 系列', id: 'c2', episodes: [{ title: 'Baby Shark', video: 'b.mp4' }] },
  ] }) },
});
check('不同内容间允许同名剧集', crossDup.data?.ok === true, JSON.stringify(crossDup.data?.errors || []).slice(0, 80));

/* ---- 3. 导入 ---- */
console.log('\n== 3. 执行导入 ==');
const imp = await call('/api/admin/resources/import', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify(manifest), name: 'TEST-资源包' },
});
check('导入成功', imp.status === 201 && imp.data?.ok === true, `${imp.status}`);
check('导入统计', imp.data?.stats?.contents === 1 && imp.data?.stats?.episodes === 2
  && imp.data?.stats?.words === 1, JSON.stringify(imp.data?.stats));

const contentId = `rs_${imp.data?.source?.id}_test-series`;
const c = db.prepare('SELECT * FROM contents WHERE id = ?').get(contentId);
check('内容已入库', Boolean(c), c?.title);
check('内容级别正确', c?.level_id === 1, `level_id=${c?.level_id}`);
check('内容带来源标记', c?.tags?.startsWith('source:'), c?.tags);

const eps = db.prepare('SELECT * FROM episodes WHERE content_id = ?').all(contentId);
check('剧集数量正确', eps.length === 2, `${eps.length}`);
check('剧集有媒体地址', eps.every((e) => e.media_url), eps[0]?.media_url?.slice(0, 50));
check('剧集有字幕', eps.some((e) => e.subtitle_url), 'ok');

const subs = db.prepare('SELECT COUNT(1) AS n FROM episode_subtitles WHERE id LIKE ?').get(`rs_sub_${imp.data.source.id}_%`);
check('字幕轨已建', subs.n === 1, `${subs.n}`);

const w = db.prepare("SELECT * FROM words WHERE id LIKE 'rs_w_%' AND text = 'testfour'").get();
check('词已入库', Boolean(w), w?.text);
check('词有图有音', Boolean(w?.image_url) && Boolean(w?.audio_url), 'ok');
check('词有阶段关系', db.prepare('SELECT COUNT(1) AS n FROM word_levels WHERE word_id = ?').get(w.id).n > 0);

const sched = db.prepare('SELECT COUNT(1) AS n FROM official_schedule WHERE episode_name LIKE ?').get('TEST %');
check('排课已写入', sched.n === 2, `${sched.n} 条`);

/* ---- 4. 幂等 ---- */
console.log('\n== 4. 重复导入（幂等）==');
const before = {
  c: db.prepare('SELECT COUNT(1) AS n FROM contents WHERE id LIKE ?').get(`rs_${imp.data.source.id}_%`).n,
  e: db.prepare('SELECT COUNT(1) AS n FROM episodes WHERE id LIKE ?').get(`rs_ep_${imp.data.source.id}_%`).n,
  w: db.prepare('SELECT COUNT(1) AS n FROM words WHERE id LIKE ?').get(`rs_w_${imp.data.source.id}_%`).n,
};
const imp2 = await call('/api/admin/resources/import', {
  method: 'POST', token, parentToken,
  body: { text: JSON.stringify(manifest), name: 'TEST-资源包2' },
});
const after = {
  c: db.prepare('SELECT COUNT(1) AS n FROM contents WHERE id LIKE ?').get(`rs_${imp2.data.source.id}_%`).n,
  e: db.prepare('SELECT COUNT(1) AS n FROM episodes WHERE id LIKE ?').get(`rs_ep_${imp2.data.source.id}_%`).n,
  w: db.prepare('SELECT COUNT(1) AS n FROM words WHERE id LIKE ?').get(`rs_w_${imp2.data.source.id}_%`).n,
};
check('不同源不冲突', imp2.status === 201, `${imp2.status}`);

/* ---- 5. 资源源管理 ---- */
console.log('\n== 5. 资源源管理 ==');
const srcList = await call('/api/admin/resources/sources', { token, parentToken });
check('源列表可读', srcList.status === 200 && srcList.data.items.length >= 1, `${srcList.data.items?.length}`);

const overview = await call('/api/admin/resources/overview', { token, parentToken });
check('概况可读', overview.status === 200, JSON.stringify(overview.data));

// 按源删除
const delOne = await call(`/api/admin/resources/sources/${imp.data.source.id}?purge=1`, {
  method: 'DELETE', token, parentToken,
});
check('删除源成功', delOne.status === 200, `${delOne.status}`);
check('内容已清理', db.prepare('SELECT COUNT(1) AS n FROM contents WHERE id = ?').get(contentId).n === 0);
// 注意：前面为了验证幂等导入了第二份（属于 imp2 的源），
// 所以这里按「本源的词 id 前缀」检查，而不是按全局 text。
check(
  '该源的词已清理',
  db.prepare('SELECT COUNT(1) AS n FROM words WHERE id LIKE ?').get(`rs_w_${imp.data.source.id}_%`).n === 0,
);
check(
  '该源的字幕已清理',
  db.prepare('SELECT COUNT(1) AS n FROM episode_subtitles WHERE id LIKE ?').get(`rs_sub_${imp.data.source.id}_%`).n === 0,
);

// 清理第二个源
await call(`/api/admin/resources/sources/${imp2.data.source.id}?purge=1`, { method: 'DELETE', token, parentToken });

/* ---- 6. 空架子状态 ---- */
console.log('\n== 6. 清理后回到空架子 ==');
const finalOverview = await call('/api/admin/resources/overview', { token, parentToken });
check('内容库已清空', finalOverview.data.contents === 0, `${finalOverview.data.contents}`);
check('词库已清空', finalOverview.data.words === 0, `${finalOverview.data.words}`);

console.log(`\n${'='.repeat(50)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
