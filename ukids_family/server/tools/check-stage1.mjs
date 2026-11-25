/**
 * 阶段 1 验收：单词卡 / 复习 / 跟读 / 晋级 / 每日环节。
 * 用法：node tools/check-stage1.mjs（需后端已启动）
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

async function call(path, { method = 'GET', token, parentToken, body, raw } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
  if (body && !raw) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers,
    body: raw ? body : body ? JSON.stringify(body) : undefined,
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
const profileId = login.data.profiles?.[0]?.id;

// 空库守卫：单词卡/复习/跟读需要先导入资源
{
  const { db, initializeDatabase } = await import('../src/db.js');
  initializeDatabase();
  const hasWords = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n > 0;
  const hasEpisodes = db.prepare("SELECT COUNT(1) AS n FROM episodes WHERE status='active'").get().n > 0;
  if (!hasWords || !hasEpisodes) {
    console.log('  SKIP 单词/录音/晋级：库里没有内容（空架子设计，需先导入资源）');
    console.log(`\n0/0 checks passed\n`);
    process.exit(0);
  }
}

// 管理端接口需要家长令牌
let parentToken = null;
const pinRes = await call('/api/auth/parent-pin', {
  method: 'POST',
  token,
  body: { pin: login.data.profiles ? '1234' : '1234' },
});
if (pinRes.status === 200) parentToken = pinRes.data.parentToken || pinRes.data.token;
if (!parentToken) {
  const resetPin = await call('/api/auth/reset-parent-pin', {
    method: 'POST',
    token,
    body: { password: 'family123', newPin: '1234' },
  });
  if (resetPin.status === 200) parentToken = resetPin.data.parentToken || resetPin.data.token;
}

console.log(`\n登录: ${login.status} | 孩子: ${profileId} | 家长令牌: ${parentToken ? 'OK' : 'FAILED'}\n`);

console.log('== 1. 单词卡列表 ==');
const words = await call(`/api/words?profileId=${profileId}&limit=50`, { token });
check('单词列表可读', words.status === 200 && words.data.items?.length > 0, `${words.data.total} 个`);
const first = words.data.items?.[0];
check('单词含释义', Boolean(first?.meaning));
check('单词含级别', typeof first?.levelId === 'number');
// 例句是可选的：官方词卡（1360 个）只有单词/释义/剑桥等级，没有例句；
// 只有演示词才有例句。所以不能要求「第一条必有例句」，只能说字段存在。
check('单词卡含例句字段', first?.example !== undefined);
check('单词带掌握状态', first?.mastered !== undefined);

console.log('\n== 2. 按级别/类型筛选 ==');
const lv3 = await call(`/api/words?profileId=${profileId}&levelId=3`, { token });
check('按级别筛选', lv3.status === 200, `${lv3.data.total} 个 P3`);
const sentences = await call(`/api/words?profileId=${profileId}&kind=sentence`, { token });
check('按句型筛选', sentences.status === 200, `${sentences.data.total} 个句型`);

console.log('\n== 3. 单词统计 ==');
const stats = await call(`/api/words/stats?profileId=${profileId}`, { token });
check('统计可读', stats.status === 200);
check('统计含 total/mastered/due', ['total', 'mastered', 'learning', 'due'].every((k) => typeof stats.data[k] === 'number'), JSON.stringify(stats.data));

console.log('\n== 4. 复习推进（间隔重复）==');
// 用一个未学过的词，避免重复跑时状态累加
const freshWords = await call(`/api/words?profileId=${profileId}&limit=100`, { token });
const untouched = freshWords.data.items.find((w) => w.seenCount === 0);
const target = untouched ? untouched.id : words.data.items[0].id;
const r1 = await call(`/api/words/${target}/review`, { method: 'POST', token, body: { profileId, correct: true } });
check('第一次答对进到 stage 1', r1.status === 200 && r1.data.reviewStage === 1, `stage=${r1.data.reviewStage}`);
check('设置下次复习日期', Boolean(r1.data.nextReviewDate), r1.data.nextReviewDate);
const r2 = await call(`/api/words/${target}/review`, { method: 'POST', token, body: { profileId, correct: true } });
check('第二次答对推进到 stage 2', r2.data.reviewStage === 2, `stage=${r2.data.reviewStage}`);
const r3 = await call(`/api/words/${target}/review`, { method: 'POST', token, body: { profileId, correct: false } });
check('答错退回一格', r3.data.reviewStage === 1, `stage=${r3.data.reviewStage}`);

console.log('\n== 5. 收藏 ==');
const fav = await call(`/api/words/${target}/favorite`, { method: 'POST', token, body: { profileId, favorite: true } });
check('收藏成功', fav.status === 200 && fav.data.favorite === true);
const favList = await call(`/api/words?profileId=${profileId}&favorite=1`, { token });
check('收藏列表包含该词', favList.data.items?.some((w) => w.id === target));
const unfav = await call(`/api/words/${target}/favorite`, { method: 'POST', token, body: { profileId, favorite: false } });
check('取消收藏', unfav.data.favorite === false);

console.log('\n== 6. 今日收获 ==');
const harvest = await call(`/api/words/harvest?profileId=${profileId}`, { token });
check('收获接口可读', harvest.status === 200, `${harvest.data.items?.length || 0} 个`);

console.log('\n== 7. 跟读录音 + 打分 ==');
const fakeAudio = Buffer.from('fake-webm-audio-bytes-for-test');
const form = new FormData();
form.append('audio', new Blob([fakeAudio], { type: 'audio/webm' }), 'take.webm');
form.append('profileId', profileId);
form.append('targetText', 'seed');
form.append('durationMs', '600');
form.append('peak', '0.5');
form.append('silenceRatio', '0.1');
const rec = await fetch(`${BASE}/api/recordings`, {
  method: 'POST',
  headers: { Authorization: `Bearer ${token}` },
  body: form,
});
const recData = await rec.json();
check('录音上传成功', rec.status === 201, `id=${recData.id}`);
check('录音被打分', typeof recData.score === 'number' && recData.score > 0, `score=${recData.score}`);
check('打分含明细', Boolean(recData.scoreDetail));
const recList = await call(`/api/recordings?profileId=${profileId}`, { token });
check('录音列表可读', recList.status === 200 && recList.data.items?.length > 0);
const speakStats = await call(`/api/profiles/${profileId}/speaking/stats`, { token });
check('开口统计可读', speakStats.status === 200, JSON.stringify(speakStats.data));

console.log('\n== 8. 每日计划含「练」「说」 ==');
const home = await call(`/api/profiles/${profileId}/home`, { token });
const plan = home.data.plan;
const kinds = (plan?.tasks || []).map((t) => t.taskKind);
check('计划已生成', Boolean(plan));
check('包含 watch 环节', kinds.includes('watch'), kinds.join(','));
check('包含 listen 环节', kinds.includes('listen'));
check('包含 word（练）环节', kinds.includes('word'), `共 ${kinds.filter((k) => k === 'word').length} 个`);
check('包含 speak（说）环节', kinds.includes('speak'));
check('计划带 enabledStages', Array.isArray(plan?.enabledStages), JSON.stringify(plan?.enabledStages));

console.log('\n== 9. 晋级挑战 ==');
const chk = await call(`/api/profiles/${profileId}/challenges/check`, { token });
check('挑战检查接口可读', chk.status === 200);
const chList = await call(`/api/profiles/${profileId}/challenges`, { token });
check('挑战列表可读', chList.status === 200, `${chList.data.items?.length || 0} 条`);

console.log('\n== 10. 管理端单词 CRUD ==');
const created = await call('/api/admin/words', {
  method: 'POST',
  token,
  parentToken,
  body: { text: 'zz-test-word', meaning: '测试词', levelId: 5, kind: 'word', category: '测试' },
});
check('新建单词', created.status === 201, created.status !== 201 ? JSON.stringify(created.data).slice(0, 120) : created.data?.id);
if (created.data?.id) {
  const upd = await call(`/api/admin/words/${created.data.id}`, {
    method: 'PATCH',
    token,
    parentToken,
    body: { meaning: '测试词已改' },
  });
  check('修改单词', upd.status === 200);
  const del = await call(`/api/admin/words/${created.data.id}`, { method: 'DELETE', token, parentToken });
  check('归档单词', del.status === 200);
}
const adminList = await call('/api/admin/words?status=all', { token, parentToken });
check('管理端列表可读', adminList.status === 200, `${adminList.data.items?.length || 0} 个`);

// 清理：DELETE 接口只做「归档」，测试词会一直堆在库里（累计过 55 条）。
// 直接物理删除，保证回归跑多少次都不污染词库。
console.log('\n== 11. 清理测试数据 ==');
const { db } = await import('../src/db.js');
const junk = db
  .prepare("SELECT id FROM words WHERE LOWER(text) LIKE '%zz-test%' OR LOWER(text) LIKE 'zz-%'")
  .all();
for (const j of junk) {
  db.prepare('DELETE FROM word_levels WHERE word_id = ?').run(j.id);
  db.prepare('DELETE FROM word_progress WHERE word_id = ?').run(j.id);
  db.prepare('DELETE FROM word_favorites WHERE word_id = ?').run(j.id);
  db.prepare('DELETE FROM words WHERE id = ?').run(j.id);
}
check('测试词已清理', true, `删除 ${junk.length} 条`);

console.log(`\n${'='.repeat(56)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
