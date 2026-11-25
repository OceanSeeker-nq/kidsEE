/**
 * 阶段 2 验收：剧集多版本媒体 + 课包
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('课包/季/合集');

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

// ---------- 找一集 ----------
const list = await call(`/api/contents?profileId=${profileId}&type=video&limit=20`, { token });
const content = list.data.items.find((c) => c.episodeCount > 0);
const detail = await call(`/api/contents/${content.id}?profileId=${profileId}`, { token });
const ep = detail.data.episodes[0];
check('找到剧集', Boolean(ep), ep?.title);

// ================= 1. 多版本媒体 =================
console.log('\n== 1. 剧集多版本媒体 ==');

const m1 = await call(`/api/admin/episodes/${ep.id}/media`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: {
    lineNo: 1,
    lineName: '主线路',
    quality: '720p',
    widthPx: 1280,
    heightPx: 720,
    bitrateKbps: 2000,
    audioTrack: 'zh',
    audioTrackName: '中文',
    mediaUrl: 'https://example.com/ep-720-zh.mp4',
    isDefault: true,
  },
});
check('创建 720p 中文', m1.status === 201, m1.data?.id);

const m2 = await call(`/api/admin/episodes/${ep.id}/media`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: {
    lineNo: 1,
    lineName: '主线路',
    quality: '1080p',
    widthPx: 1920,
    heightPx: 1080,
    bitrateKbps: 5000,
    audioTrack: 'en',
    audioTrackName: 'English',
    mediaUrl: 'https://example.com/ep-1080-en.mp4',
  },
});
check('创建 1080p 英文', m2.status === 201);

const m3 = await call(`/api/admin/episodes/${ep.id}/media`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: {
    lineNo: 2,
    lineName: '备用线路',
    quality: '720p',
    bitrateKbps: 1800,
    audioTrack: 'zh',
    mediaUrl: 'https://example.com/backup-720.mp4',
  },
});
check('创建备用线路', m3.status === 201);

const bad = await call(`/api/admin/episodes/${ep.id}/media`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { quality: '720p' },
});
check('缺 URL 被拒', bad.status === 400);

const mediaList = await call(`/api/episodes/${ep.id}/media`, { token });
check('列表返回 3 条', mediaList.data.items?.length === 3, String(mediaList.data.items?.length));
const opts = mediaList.data.options;
check('有 2 条线路', opts.lines?.length === 2, String(opts.lines?.length));
check('有 2 个音轨', opts.audioTracks?.length === 2, JSON.stringify(opts.audioTracks?.map((t) => t.code)));
check('有默认媒体', Boolean(opts.defaultMediaId));
check('hasVariants = true', opts.hasVariants === true);

const upd = await call(`/api/admin/media/${m2.data.id}`, {
  method: 'PATCH',
  token,
  parentToken: pt,
  body: { isDefault: true },
});
check('切换默认媒体', upd.status === 200 && upd.data.isDefault === true);

const afterDefault = await call(`/api/episodes/${ep.id}/media`, { token });
check('默认已切换', afterDefault.data.options.defaultMediaId === m2.data.id);

// 清理
for (const m of [m1, m2, m3]) {
  await call(`/api/admin/media/${m.data.id}`, { method: 'DELETE', token, parentToken: pt });
}

// ================= 2. 课包 =================
console.log('\n== 2. 课包 ==');

const c1 = await call(`/api/admin/contents/${content.id}/courses`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: '自然拼读入门', description: '顺序解锁', unlockMode: 'sequential' },
});
check('创建课包', c1.status === 201, c1.data?.title);
const courseId = c1.data?.id;

const eps = detail.data.episodes;
const s1 = await call(`/api/admin/courses/${courseId}/steps`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: '第一步', episodeId: eps[0].id },
});
check('添加步骤 1', s1.status === 201, s1.data?.id);
const s2 = await call(`/api/admin/courses/${courseId}/steps`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: '第二步', episodeId: eps[Math.min(1, eps.length - 1)].id },
});
check('添加步骤 2', s2.status === 201);

const courseDetail = await call(`/api/admin/courses/${courseId}`, { token, parentToken: pt });
check('课包有 2 步', courseDetail.data?.steps?.length === 2, String(courseDetail.data?.steps?.length));

// 孩子端
const childCourse = await call(`/api/courses/${courseId}?profileId=${profileId}`, { token });
check('孩子端可读课包', childCourse.status === 200);
check('第 1 步已解锁', childCourse.data.steps[0].unlocked === true);
check('第 2 步未解锁', childCourse.data.steps[1].unlocked === false);

const locked = await call(`/api/courses/${courseId}/steps/2/complete`, {
  method: 'POST',
  token,
  body: { profileId, score: 90 },
});
check('跳步被拒', locked.status === 400, locked.data?.message);

const done1 = await call(`/api/courses/${courseId}/steps/1/complete`, {
  method: 'POST',
  token,
  body: { profileId, score: 85 },
});
check('完成第 1 步', done1.status === 200 && done1.data.stepNo === 1);

const afterStep1 = await call(`/api/courses/${courseId}?profileId=${profileId}`, { token });
check('第 2 步解锁', afterStep1.data.steps[1].unlocked === true);
check('进度 50%', afterStep1.data.progress.percent === 50, `${afterStep1.data.progress.percent}%`);

const done2 = await call(`/api/courses/${courseId}/steps/2/complete`, {
  method: 'POST',
  token,
  body: { profileId, score: 95 },
});
check('完成第 2 步', done2.status === 200 && done2.data.completed === true);

// free 模式
const c2 = await call(`/api/admin/contents/${content.id}/courses`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: '自由课包', unlockMode: 'free' },
});
const freeCourseId = c2.data?.id;
await call(`/api/admin/courses/${freeCourseId}/steps`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: 'f1', episodeId: eps[0].id },
});
await call(`/api/admin/courses/${freeCourseId}/steps`, {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: 'f2', episodeId: eps[0].id },
});
const freeCourse = await call(`/api/courses/${freeCourseId}?profileId=${profileId}`, { token });
check('free 模式全解锁', freeCourse.data.steps.every((s) => s.unlocked === true));

// 清理
await call(`/api/admin/courses/${courseId}`, { method: 'DELETE', token, parentToken: pt });
await call(`/api/admin/courses/${freeCourseId}`, { method: 'DELETE', token, parentToken: pt });
db.prepare('DELETE FROM course_steps WHERE course_id IN (?, ?)').run(courseId, freeCourseId);
db.prepare('DELETE FROM course_progress WHERE course_id IN (?, ?)').run(courseId, freeCourseId);
db.prepare('DELETE FROM courses WHERE id IN (?, ?)').run(courseId, freeCourseId);
db.prepare('DELETE FROM episode_media WHERE episode_id = ?').run(ep.id);
console.log('\n  (测试数据已清理)');

console.log(`\n${'='.repeat(50)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
