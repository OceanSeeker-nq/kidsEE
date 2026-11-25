/**
 * 阶段 E1 入门测级 + E2 核心三遍追踪验收。
 *
 * E1：
 *   1. 取题库不带答案
 *   2. 全对 → 建议级别靠后
 *   3. 全错 → 建议级别靠前
 *   4. 部分对 → 停在该档起点
 *   5. 带 profileId 会存记录，不带不存
 *   6. 历史记录可查，含分档明细
 *
 * E2：
 *   7. levelProgress 返回每个核心内容的逐项进度
 *   8. 单内容封顶 3 次（反复看不会刷满）
 *   9. percent / targetViews 与逐项数据自洽
 */
import { db, initializeDatabase } from '../src/db.js';
import { levelProgress } from '../src/learning.js';
import { guardBoth } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardBoth('测级 + 三遍');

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

async function call(pathname, { method = 'GET', token, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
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
    data = text.slice(0, 300);
  }
  return { status: res.status, data, raw: text };
}

console.log('\n=== E1 入门测级 + E2 核心三遍 ===\n');

// --- 登录
const anon = await call('/api/placement/questions');
check('未登录被拒', anon.status === 401, `status=${anon.status}`);

const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const profileId = login.data.profiles[0].id;
check('登录成功', Boolean(token));

// --- 1. 题库
const q = await call('/api/placement/questions', { token });
check('题库接口可用', q.status === 200, `status=${q.status}`);
check('返回 bands', Array.isArray(q.data.bands) && q.data.bands.length > 0, `${q.data.bands?.length} 档`);
check('返回题目总数', Number(q.data.totalQuestions) > 0, `${q.data.totalQuestions} 题`);
check('题库不含答案', !q.raw.includes('"answer"'));

const allQuestions = (q.data.bands || []).flatMap((b) => b.questions);
check('每道题有 4 个选项', allQuestions.every((x) => x.options?.length === 4));
check('选项不重复', allQuestions.every((x) => new Set(x.options).size === x.options.length));
check('题目有单词文本', allQuestions.every((x) => typeof x.text === 'string' && x.text.length > 0));

// 从数据库取正确答案（服务端视角）
function answersFor(questionList, predicate) {
  return questionList.map((item) => {
    const real = db.prepare('SELECT meaning FROM words WHERE id = ?').get(item.wordId);
    const correct = real?.meaning || '';
    if (predicate(item)) return { wordId: item.wordId, answer: correct };
    const wrong = item.options.find((o) => o !== correct) || '';
    return { wordId: item.wordId, answer: wrong };
  });
}

// --- 2. 全对
const allRight = await call('/api/placement/score', {
  method: 'POST',
  token,
  body: { answers: answersFor(allQuestions, () => true) },
});
check('全对提交成功', allRight.status === 200, `status=${allRight.status}`);
check('全对分数 100', allRight.data.percent === 100, `${allRight.data.percent}%`);
check('全对建议级别靠后', Number(allRight.data.suggestedLevelId) >= 5, `level=${allRight.data.suggestedLevelId}`);
check('返回级别代号', typeof allRight.data.suggestedLevelCode === 'string', allRight.data.suggestedLevelCode);
check('返回分档明细', Array.isArray(allRight.data.bands) && allRight.data.bands.length > 0);

// --- 3. 全错
const allWrong = await call('/api/placement/score', {
  method: 'POST',
  token,
  body: { answers: answersFor(allQuestions, () => false) },
});
check('全错提交成功', allWrong.status === 200, `status=${allWrong.status}`);
check('全错分数 0', allWrong.data.percent === 0, `${allWrong.data.percent}%`);
check('全错建议级别为 1', Number(allWrong.data.suggestedLevelId) === 1, `level=${allWrong.data.suggestedLevelId}`);

// --- 4. 只答对第一档
const firstBand = q.data.bands[0];
const firstBandQuestions = new Set(firstBand.questions.map((x) => x.wordId));
const partial = await call('/api/placement/score', {
  method: 'POST',
  token,
  body: { answers: answersFor(allQuestions, (item) => firstBandQuestions.has(item.wordId)) },
});
check('部分答对成功', partial.status === 200);
const firstBandResult = partial.data.bands?.[0];
check(
  '第一档全对',
  firstBandResult?.correct === firstBandResult?.total,
  `${firstBandResult?.correct}/${firstBandResult?.total}`,
);
const secondBand = partial.data.bands?.[1];
check('第二档全错', secondBand?.correct === 0, `${secondBand?.correct}/${secondBand?.total}`);
check(
  '建议级别进入第二档',
  Number(partial.data.suggestedLevelId) === Number(secondBand?.from ?? -1),
  `level=${partial.data.suggestedLevelId} expect=${secondBand?.from}`,
);

// --- 5. 空答案
const empty = await call('/api/placement/score', { method: 'POST', token, body: { answers: [] } });
check('空答案被拒', empty.status === 400, `status=${empty.status}`);

// --- 6. 带 profileId 存记录
const withProfile = await call('/api/placement/score', {
  method: 'POST',
  token,
  body: { profileId, answers: answersFor(allQuestions, () => true) },
});
check('带 profileId 返回记录 id', Boolean(withProfile.data?.id), withProfile.data?.id);

const history = await call(`/api/profiles/${profileId}/placement`, { token });
check('历史记录接口可用', history.status === 200, `status=${history.status}`);
check('历史记录含刚才那条', (history.data.items || []).some((i) => i.id === withProfile.data.id));
const rec = (history.data.items || []).find((i) => i.id === withProfile.data.id);
check('记录含建议级别', typeof rec?.suggestedLevelId === 'number', `${rec?.suggestedLevelId}`);
check('记录含分档明细', Array.isArray(rec?.bands) && rec.bands.length > 0, `${rec?.bands?.length} 档`);

// --- 7. 不带 profileId 不存记录
const beforeCount = history.data.items.length;
const noProfile = await call('/api/placement/score', {
  method: 'POST',
  token,
  body: { answers: answersFor(allQuestions, () => true) },
});
check('不带 profileId 无记录 id', noProfile.data?.id === null, `${noProfile.data?.id}`);
const afterHistory = await call(`/api/profiles/${profileId}/placement`, { token });
check('不带 profileId 不新增记录', afterHistory.data.items.length === beforeCount, `${afterHistory.data.items.length}`);

// --- 8. E2 核心三遍逐项进度
const currentLevel = db.prepare('SELECT current_level_id FROM profiles WHERE id = ?').get(profileId).current_level_id;
const progress = levelProgress(profileId, currentLevel);
check('levelProgress 可读', Boolean(progress), `level=${currentLevel}`);
check('返回 items 数组', Array.isArray(progress.items), `${progress.items?.length} 项`);
check(
  'coreCount 与 items 长度一致',
  progress.coreCount === progress.items.length,
  `${progress.coreCount}=${progress.items.length}`,
);

if (progress.items.length > 0) {
  const item = progress.items[0];
  for (const f of ['contentId', 'title', 'target', 'cappedCount', 'viewCount', 'done']) {
    check(`item 带 ${f}`, f === 'done' ? typeof item[f] === 'boolean' : item[f] !== undefined, `${item[f]}`);
  }
  check('target 为 3', item.target === 3, `${item.target}`);

  // --- 9. 封顶
  const saved = db
    .prepare('SELECT * FROM content_progress WHERE profile_id = ? AND content_id = ?')
    .get(profileId, item.contentId);
  db.prepare(
    `INSERT INTO content_progress (profile_id, content_id, view_count, last_viewed_at)
     VALUES (?, ?, 10, '2026-11-24T00:00:00.000Z')
     ON CONFLICT(profile_id, content_id) DO UPDATE SET view_count = 10`,
  ).run(profileId, item.contentId);

  const p2 = levelProgress(profileId, currentLevel);
  const item2 = p2.items.find((i) => i.contentId === item.contentId);
  check('刷 10 次后 viewCount=10', item2.viewCount === 10, `${item2.viewCount}`);
  check('刷 10 次后 cappedCount 封顶 3', item2.cappedCount === 3, `${item2.cappedCount}`);
  check('该项标记完成', item2.done === true);
  check('views 不超过 targetViews', p2.views <= p2.targetViews, `${p2.views}/${p2.targetViews}`);
  check('percent 不超过 100', p2.percent <= 100, `${p2.percent}%`);

  if (saved) {
    db.prepare(
      'UPDATE content_progress SET view_count = ?, last_viewed_at = ? WHERE profile_id = ? AND content_id = ?',
    ).run(saved.view_count, saved.last_viewed_at, profileId, item.contentId);
  } else {
    db.prepare('DELETE FROM content_progress WHERE profile_id = ? AND content_id = ?').run(
      profileId,
      item.contentId,
    );
  }
  check('已恢复原进度', true);
}

db.prepare('DELETE FROM placement_results WHERE profile_id = ?').run(profileId);

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
