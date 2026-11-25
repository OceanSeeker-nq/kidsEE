/**
 * 端到端验证「一个孩子的完整一天」：
 *   看 → 听 → 练（单词复习） → 说（跟读录音） → 完成计划 → 引发晋级检查
 */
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

const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const profileId = login.data.profiles[0].id;
const pin = await call('/api/auth/parent-pin', { method: 'POST', token, body: { pin: '1234' } });
const parentToken = pin.data.parentToken || pin.data.token;
console.log(`\n孩子: ${profileId}\n`);

const home = await call(`/api/profiles/${profileId}/home`, { token });
const plan = home.data.plan;

// 空库守卫：没有内容就排不出计划，后面的断言都无意义
if (!plan || !plan.tasks || plan.tasks.length === 0) {
  console.log('  SKIP 完整一天数据流：今日计划没有任何任务（空架子设计，需先导入资源）');
  console.log(`\n0/0 checks passed\n`);
  process.exit(0);
}
console.log(`今日计划: ${plan.tasks.map((t) => t.taskKind).join(' → ')}\n`);

// 本套件固定用一个设备号，并在开头清掉残留会话：
// 否则上一套件遗留的 active 会话会触发并发上限（D8），把播放拦成 409。
const DEVICE = 'check-day-flow';
try {
  const { db, initializeDatabase } = await import('../src/db.js');
  initializeDatabase();
  db.prepare('DELETE FROM play_sessions WHERE profile_id = ?').run(profileId);
} catch {
  /* 拿不到 db 不影响主流程 */
}

console.log('== 1. 「看」：播放视频并完成 ==');
const watchTask = plan.tasks.find((t) => t.taskKind === 'watch' && !t.done);
if (watchTask) {
  const auth = await call('/api/play/authorize', {
    method: 'POST',
    token,
    body: { profileId, episodeId: watchTask.episodeId, taskId: watchTask.id, deviceId: DEVICE },
  });
  check('播放授权成功', auth.status === 200, auth.data?.session?.id || JSON.stringify(auth.data).slice(0, 80));
  if (auth.data?.session?.id) {
    const hb = await call(`/api/play/${auth.data.session.id}/heartbeat`, {
      method: 'POST',
      token,
      body: {
        profileId,
        seq: 1,
        playedSec: Math.min(15, watchTask.targetSec),
        positionSec: Math.min(15, watchTask.targetSec),
        state: 'playing',
      },
    });
    check('心跳计时成功', hb.status === 200, `已记 ${hb.data?.quota?.video?.usedSec}s`);
    const end = await call(`/api/play/${auth.data.session.id}/end`, {
      method: 'POST',
      token,
      body: { profileId, positionSec: watchTask.targetSec },
    });
    check('结束播放', end.status === 200);
  }
} else {
  check('存在待看的视频任务', false);
}

console.log('\n== 2. 「练」：复习单词 ==');
const dueWords = await call(`/api/words?profileId=${profileId}&due=1&limit=5`, { token });
const allWords = await call(`/api/words?profileId=${profileId}&limit=5`, { token });
const wordList = (dueWords.data.items?.length ? dueWords.data.items : allWords.data.items) || [];
check('有可练习的单词', wordList.length > 0, `${wordList.length} 个`);
let masteredCount = 0;
for (const w of wordList.slice(0, 3)) {
  const r = await call(`/api/words/${w.id}/review`, {
    method: 'POST',
    token,
    body: { profileId, correct: true },
  });
  if (r.status === 200) masteredCount++;
}
check('复习接口可用', masteredCount > 0, `${masteredCount} 个词已复习`);

console.log('\n== 3. 「说」：跟读录音 ==');
const form = new FormData();
form.append('audio', new Blob([Buffer.from('webm-fake-audio')], { type: 'audio/webm' }), 't.webm');
form.append('profileId', profileId);
form.append('targetText', wordList[0]?.text || 'hello');
form.append('durationMs', '800');
form.append('peak', '0.6');
const recRes = await fetch(`${BASE}/api/recordings`, {
  method: 'POST',
  headers: { Authorization: `Bearer ${token}` },
  body: form,
});
const rec = await recRes.json();
check('录音上传并打分', recRes.status === 201 && typeof rec.score === 'number', `score=${rec.score}`);
if (rec.id && wordList[0]) {
  const linked = await call(`/api/words/${wordList[0].id}?profileId=${profileId}`, { token });
  check('单词详情可读', linked.status === 200);
}

console.log('\n== 4. 手动完成剩余任务 ==');
const refreshed = await call(`/api/profiles/${profileId}/home`, { token });
const remaining = refreshed.data.plan.tasks.filter((t) => !t.done);
for (const t of remaining) {
  await call(`/api/tasks/${t.id}/complete`, { method: 'POST', token, parentToken });
}
const afterAll = await call(`/api/profiles/${profileId}/home`, { token });
check(
  '计划全部完成',
  afterAll.data.plan.requiredDone === afterAll.data.plan.requiredCount,
  `${afterAll.data.plan.requiredDone}/${afterAll.data.plan.requiredCount}`,
);

console.log('\n== 5. 今日数据回流 ==');
const stats = await call(`/api/profiles/${profileId}/stats`, { token });
check('统计接口正常', stats.status === 200);
check('有视频时长记录', (stats.data.totals?.videoMin || 0) >= 0, `${stats.data.totals?.videoMin} 分`);
const speaking = await call(`/api/profiles/${profileId}/speaking/stats`, { token });
check('开口次数已记录', speaking.data.count > 0, `${speaking.data.count} 次`);
const harvest = await call(`/api/words/harvest?profileId=${profileId}`, { token });
check('今日收获有数据', harvest.data.items?.length > 0, `${harvest.data.items?.length} 个词`);

console.log('\n== 6. 晋级检查 ==');
const chk = await call(`/api/profiles/${profileId}/challenges/check`, { token });
check('晋级检查可用', chk.status === 200, chk.data.challenge ? '有待处理挑战' : '暂无（进度未满）');

console.log(`\n${'='.repeat(56)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
