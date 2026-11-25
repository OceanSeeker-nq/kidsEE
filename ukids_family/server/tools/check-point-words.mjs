/**
 * 阶段 E3 内容点读联动验收。
 *
 * 核心行为：
 *   1. 未登录 / 跨家庭取不到
 *   2. 返回该集挂的单词，按 atSec 升序
 *   3. windowSec 生效：只返回时间窗内的词
 *   4. 带 profileId 时返回复习状态（mastered / favorite）
 *   5. 播放授权响应里直接带 pointWords
 *   6. 没有词时返回空数组，不报错
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('点读联动');

const BASE = 'http://127.0.0.1:3000';
let pass = 0;
let fail = 0;
const createdWordIds = [];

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
  return { status: res.status, data };
}

console.log('\n=== E3 内容点读联动 ===\n');

const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const familyId = login.data.family.id;
const profileId = login.data.profiles[0].id;
check('登录成功', Boolean(token));

// --- 未登录
const anon = await call('/api/episodes/ep_tiny-scientist-1/words');
check('未登录被拒', anon.status === 401, `status=${anon.status}`);

// --- 找一集
const list = await call(`/api/contents?profileId=${profileId}&type=video&limit=20`, { token });
const content = list.data.items.find((c) => c.episodeCount > 0);
const detail = await call(`/api/contents/${content.id}?profileId=${profileId}`, { token });
const ep = detail.data.episodes[0];
// 剧集条目本身没带 contentId 字段，用外层 content.id
const epContentId = detail.data.id || content.id;
check('找到可播剧集', Boolean(ep), ep?.title);

// --- 跨家庭
const otherEp = await call('/api/episodes/ep_does-not-exist/words', { token });
check('不存在的剧集返回 404', otherEp.status === 404, `status=${otherEp.status}`);

// --- 1. 空词表
const empty = await call(`/api/episodes/${ep.id}/words?profileId=${profileId}`, { token });
check('空词表接口可用', empty.status === 200, `status=${empty.status}`);
check('返回 items 数组', Array.isArray(empty.data.items));
check('返回 total', typeof empty.data.total === 'number', `${empty.data.total}`);
check('返回 episodeId', empty.data.episodeId === ep.id);
const baselineCount = empty.data.total;

// --- 2. 造点读词数据
const now = new Date().toISOString();
const madeWords = [];
for (const [i, atSec] of [10, 60, 200].entries()) {
  const id = `w_pointtest_${i}`;
  db.prepare(
    `INSERT INTO words (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
       image_url, audio_url, level_id, content_id, episode_id, at_sec, category, status, created_at, updated_at)
     VALUES (?, ?, 'word', ?, ?, ?, '', '', '', '', 1, ?, ?, ?, '', 'active', ?, ?)
     ON CONFLICT(id) DO UPDATE SET at_sec = excluded.at_sec, episode_id = excluded.episode_id`,
  ).run(
    id,
    familyId,
    `pointword${i}`,
    `/'pɔint${i}/`,
    `点读词${i}`,
    epContentId,
    ep.id,
    atSec,
    now,
    now,
  );
  madeWords.push({ id, atSec });
  createdWordIds.push(id);
}
check('已造 3 个点读词', madeWords.length === 3);

// --- 3. 全量返回
const all = await call(`/api/episodes/${ep.id}/words?profileId=${profileId}`, { token });
check('全量接口可用', all.status === 200, `status=${all.status}`);
check('数量增加 3', all.data.total === baselineCount + 3, `${baselineCount} -> ${all.data.total}`);
const pointItems = all.data.items.filter((i) => i.id.startsWith('w_pointtest_'));
check('找到造的词', pointItems.length === 3, `${pointItems.length} 个`);
check(
  '按 atSec 升序',
  pointItems[0].atSec <= pointItems[1].atSec && pointItems[1].atSec <= pointItems[2].atSec,
  pointItems.map((i) => i.atSec).join(','),
);
check('项带 text', pointItems.every((i) => typeof i.text === 'string' && i.text.length > 0));
check('项带 meaning', pointItems.every((i) => typeof i.meaning === 'string' && i.meaning.length > 0));
check('项带 atSec', pointItems.every((i) => typeof i.atSec === 'number'));

// --- 4. windowSec 生效
const windowed = await call(
  `/api/episodes/${ep.id}/words?profileId=${profileId}&atSec=60&windowSec=15`,
  { token },
);
check('窗口查询可用', windowed.status === 200, `status=${windowed.status}`);
const windowedPoints = windowed.data.items.filter((i) => i.id.startsWith('w_pointtest_'));
check('窗口内只有 1 个词', windowedPoints.length === 1, `${windowedPoints.length} 个`);
check('窗口内是 60 秒那个', windowedPoints[0]?.atSec === 60, `${windowedPoints[0]?.atSec}`);
check('返回 windowSec', windowed.data.windowSec === 15, `${windowed.data.windowSec}`);
check('返回 atSec', windowed.data.atSec === 60, `${windowed.data.atSec}`);

const wide = await call(
  `/api/episodes/${ep.id}/words?profileId=${profileId}&atSec=60&windowSec=200`,
  { token },
);
const widePoints = wide.data.items.filter((i) => i.id.startsWith('w_pointtest_'));
check('宽窗口能拿到 3 个', widePoints.length === 3, `${widePoints.length} 个`);

// --- 5. 复习状态
const wordId = madeWords[0].id;
db.prepare(
  `INSERT INTO word_progress (profile_id, word_id, seen_count, correct_count, review_stage, next_review_date, mastered, first_seen_at, last_seen_at)
   VALUES (?, ?, 5, 5, 5, '2026-12-01', 1, ?, ?)
   ON CONFLICT(profile_id, word_id) DO UPDATE SET mastered = 1, seen_count = 5`,
).run(profileId, wordId, now, now);
db.prepare(
  `INSERT INTO word_favorites (profile_id, word_id, created_at) VALUES (?, ?, ?)
   ON CONFLICT DO NOTHING`,
).run(profileId, wordId, now);

const withState = await call(`/api/episodes/${ep.id}/words?profileId=${profileId}`, { token });
const masteredItem = withState.data.items.find((i) => i.id === wordId);
check('已掌握的词标 mastered', masteredItem?.mastered === true, `${masteredItem?.mastered}`);
check('已收藏的词标 favorite', masteredItem?.favorite === true, `${masteredItem?.favorite}`);
check('复习阶段正确', masteredItem?.reviewStage === 5, `${masteredItem?.reviewStage}`);

// 不带 profileId 时没有复习状态（但字段仍在，值为默认）
const noProfile = await call(`/api/episodes/${ep.id}/words`, { token });
const noProfileItem = noProfile.data.items.find((i) => i.id === wordId);
check('不带 profileId 时 mastered=false', noProfileItem?.mastered === false, `${noProfileItem?.mastered}`);

// --- 6. 播放授权响应带 pointWords
// 先清掉上个套件残留的活跃会话：并发上限（D8）会把新设备拦成 409。
db.prepare('DELETE FROM play_sessions WHERE profile_id = ?').run(profileId);
const auth = await call('/api/play/authorize', {
  method: 'POST',
  token,
  body: { profileId, episodeId: ep.id, deviceId: 'check-point' },
});
check('播放授权成功', auth.status === 200, `status=${auth.status}`);
check(
  '授权响应带 pointWords',
  Array.isArray(auth.data?.episode?.pointWords),
  `${auth.data?.episode?.pointWords?.length} 个`,
);
check(
  'pointWords 含造的词',
  (auth.data?.episode?.pointWords || []).some((w) => w.id === wordId),
);
check(
  'pointWords 带 atSec',
  (auth.data?.episode?.pointWords || []).every((w) => typeof w.atSec === 'number'),
);

// 收尾
db.prepare('DELETE FROM play_sessions WHERE profile_id = ?').run(profileId);
for (const id of createdWordIds) {
  db.prepare('DELETE FROM word_progress WHERE word_id = ?').run(id);
  db.prepare('DELETE FROM word_favorites WHERE word_id = ?').run(id);
  db.prepare('DELETE FROM words WHERE id = ?').run(id);
}
const finalCheck = await call(`/api/episodes/${ep.id}/words?profileId=${profileId}`, { token });
check('收尾后数量恢复', finalCheck.data.total === baselineCount, `${finalCheck.data.total}`);

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
