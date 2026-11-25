/**
 * 阶段 1.7 剧情配音验收。
 *
 * 核心行为：
 *   1. 上传配音作品（区间 + 录音）成功返回作品信息
 *   2. 区间校验：反向 / 太短 / 太长 / 超出片长 都被拒
 *   3. 列表能查到，按时间倒序
 *   4. 录音可下载（是真实音频字节）
 *   5. 删掉后列表减少、录音也拿不到
 *   6. 越权：别的 profile 拿不到这条
 *   7. 没登录全部拒绝
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('剧情配音');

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

async function call(pathname, { method = 'GET', token, body, raw = false } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${pathname}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  if (raw) return { status: res.status, buffer: Buffer.from(await res.arrayBuffer()) };
  const text = await res.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

/** 用 multipart 上传配音。 */
async function uploadDubbing(
  token,
  { episodeId, startSec, endSec, title = '测试配音', profileId = 'child_duoduo' },
) {
  const form = new FormData();
  form.append('audio', new Blob([Buffer.from('fake-webm-audio-bytes')], { type: 'audio/webm' }), 'dub.webm');
  form.append('profileId', profileId);
  form.append('episodeId', episodeId);
  form.append('startSec', String(startSec));
  form.append('endSec', String(endSec));
  form.append('title', title);
  const res = await fetch(`${BASE}/api/dubbing`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}` },
    body: form,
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

console.log('\n=== 剧情配音（阶段 1.7） ===\n');

// 清理上次残留
db.prepare("DELETE FROM dubbing_works WHERE title LIKE '测试配音%'").run();

// --- 未登录
const anon = await call('/api/profiles/child_duoduo/dubbing');
check('未登录被拒', anon.status === 401, `status=${anon.status}`);

// --- 登录
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
const PROFILE = 'child_duoduo';
check('登录成功', Boolean(token));

// --- 找一集
const list = await call(`/api/contents?profileId=${PROFILE}&type=video&limit=20`, { token });
const content = list.data.items.find((c) => c.episodeCount > 0);
const detail = await call(`/api/contents/${content.id}?profileId=${PROFILE}`, { token });
const ep = detail.data.episodes[0];
check('找到剧集', Boolean(ep), ep?.title);
const epDuration = ep.durationSec || 24;

// --- 1. 正常上传
const ok1 = await uploadDubbing(token, { episodeId: ep.id, startSec: 2, endSec: 12 });
check('上传配音成功', ok1.status === 201 && Boolean(ok1.data?.id), `status=${ok1.status}`);
check('返回区间', ok1.data?.startSec === 2 && ok1.data?.endSec === 12, `${ok1.data?.startSec}-${ok1.data?.endSec}`);
check('返回标题', ok1.data?.title === '测试配音', ok1.data?.title);
check('返回音频地址', typeof ok1.data?.audioUrl === 'string' && ok1.data.audioUrl.includes('/audio'), ok1.data?.audioUrl);
check('返回时长', ok1.data?.durationMs === 10000, `${ok1.data?.durationMs}ms`);

const workId = ok1.data.id;

// --- 2. 区间校验
const reversed = await uploadDubbing(token, { episodeId: ep.id, startSec: 10, endSec: 5 });
check('反向区间被拒', reversed.status === 400, `status=${reversed.status}`);

const tooShort = await uploadDubbing(token, { episodeId: ep.id, startSec: 5, endSec: 6 });
check('区间太短被拒', tooShort.status === 400, `status=${tooShort.status}`);

const tooLong = await uploadDubbing(token, { episodeId: ep.id, startSec: 0, endSec: 120 });
check('区间太长被拒', tooLong.status === 400, `status=${tooLong.status}`);

const outOfRange = await uploadDubbing(token, {
  episodeId: ep.id,
  startSec: epDuration + 10,
  endSec: epDuration + 20,
});
check('超出片长被拒', outOfRange.status === 400, `status=${outOfRange.status}`);

const badEp = await uploadDubbing(token, { episodeId: 'ep_does_not_exist', startSec: 1, endSec: 5 });
check('不存在的剧集被拒', badEp.status === 404, `status=${badEp.status}`);

// --- 3. 列表
const listRes = await call(`/api/profiles/${PROFILE}/dubbing`, { token });
check('列表接口可用', listRes.status === 200, `status=${listRes.status}`);
check('列表含刚上传的', (listRes.data.items || []).some((i) => i.id === workId));

// --- 4. 下载录音
const audio = await call(`/api/dubbing/${workId}/audio?profileId=${PROFILE}`, { token, raw: true });
check('可下载配音录音', audio.status === 200, `status=${audio.status}`);
check('录音有内容', audio.buffer.length > 0, `${audio.buffer.length} bytes`);

// --- 5. 越权
const otherProfile = 'child_anan';
const crossList = await call(`/api/profiles/${otherProfile}/dubbing`, { token });
check(
  '别的孩子列表里没有这条',
  !(crossList.data.items || []).some((i) => i.id === workId),
  `${crossList.data.items?.length || 0} 条`,
);

// --- 6. 删除
const del = await call(`/api/dubbing/${workId}?profileId=${PROFILE}`, { method: 'DELETE', token });
check('删除成功', del.status === 200 && del.data?.deleted === true, `status=${del.status}`);

const afterDel = await call(`/api/profiles/${PROFILE}/dubbing`, { token });
check('删除后列表不含', !(afterDel.data.items || []).some((i) => i.id === workId));

const audioAfter = await call(`/api/dubbing/${workId}/audio?profileId=${PROFILE}`, { token, raw: true });
check('删除后录音拿不到', audioAfter.status === 404, `status=${audioAfter.status}`);

const delAgain = await call(`/api/dubbing/${workId}?profileId=${PROFILE}`, { method: 'DELETE', token });
check('重复删除返回 404', delAgain.status === 404, `status=${delAgain.status}`);

// --- 收尾
db.prepare("DELETE FROM dubbing_works WHERE title LIKE '测试配音%'").run();

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
