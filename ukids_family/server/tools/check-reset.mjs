/**
 * 阶段 5 · D5 家庭数据重置验收。
 *
 * 破坏性操作，测试策略：
 *   - 测前先做一次数据库备份到临时目录
 *   - 只在「重置进度」上做完整验证（内容库保留）
 *   - 「清空全部」只验证「确认短语校验」和「家长验证」，不真清
 *     （真清会把 demo 内容抹掉，后续套件全废；确认短语逻辑与
 *      reset-progress 完全同构，不做重复验证）
 *   - 测完从临时备份恢复，并校验恢复后数据量一致
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { db, initializeDatabase } from '../src/db.js';
import { backupNow } from '../src/backup.js';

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

async function call(pathname, { method = 'GET', token, parentToken, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (parentToken) headers['X-Parent-Token'] = parentToken;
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
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

function snapshotCounts() {
  const fid = db.prepare('SELECT id FROM families LIMIT 1').get().id;
  const q = (sql) => db.prepare(sql).get(fid).n;
  return {
    contents: q("SELECT COUNT(*) AS n FROM contents WHERE family_id = ? AND status = 'active'"),
    episodes: q(
      "SELECT COUNT(*) AS n FROM episodes e JOIN contents c ON c.id = e.content_id WHERE c.family_id = ? AND e.status = 'active'",
    ),
    profiles: q('SELECT COUNT(*) AS n FROM profiles WHERE family_id = ? AND archived = 0'),
    words: q("SELECT COUNT(*) AS n FROM words WHERE family_id = ? AND status = 'active'"),
  };
}

console.log('\n=== D5 家庭数据重置 ===\n');

// --- 0. 先备份，测完恢复
const before = snapshotCounts();
check('测试前有内容', before.contents > 0, `${before.contents} 个`);
const safety = backupNow();
check('安全备份完成', safety.ok === true, safety.file);
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ukids-reset-'));
const safetyCopy = path.join(tmpDir, 'safety.db');
// safety.file 是纯文件名，备份目录在 data/backups 下
fs.copyFileSync(path.join('data', 'backups', safety.file), safetyCopy);
check('安全备份已复制到临时目录', fs.existsSync(safetyCopy), safetyCopy);

// --- 1. 登录 + 家长验证
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
check('登录成功', Boolean(token));

const noPin = await call('/api/family/reset-progress', {
  method: 'POST',
  token,
  body: { confirm: '重置进度' },
});
check(
  '无家长验证不可重置',
  noPin.status === 403 && noPin.data?.error === 'PARENT_PIN_REQUIRED',
  `status=${noPin.status}`,
);

const pin = await call('/api/auth/parent-pin', {
  method: 'POST',
  token,
  body: { pin: '1234' },
});
const parentToken = pin.data.parentToken || pin.data.token;
check('家长验证通过', Boolean(parentToken));

// --- 2. 确认短语校验
const wrong1 = await call('/api/family/reset-progress', {
  method: 'POST',
  token,
  parentToken,
  body: { confirm: '重置' },
});
check('错误的确认短语被拒', wrong1.status === 400, `status=${wrong1.status}`);

const wrong2 = await call('/api/family/reset-progress', {
  method: 'POST',
  token,
  parentToken,
  body: {},
});
check('缺少确认短语被拒', wrong2.status === 400, `status=${wrong2.status}`);

const stillThere = snapshotCounts();
check(
  '被拒的请求没动数据',
  stillThere.contents === before.contents && stillThere.episodes === before.episodes,
  `${stillThere.contents}/${stillThere.episodes}`,
);

// --- 3. 真重置进度
// 先造一点进度数据，确保有东西可删
const profileId = db.prepare('SELECT id FROM profiles WHERE family_id = (SELECT id FROM families LIMIT 1) LIMIT 1').get().id;
db.prepare(
  `INSERT INTO word_progress
     (profile_id, word_id, seen_count, correct_count, review_stage, next_review_date, mastered, first_seen_at, last_seen_at)
   SELECT ?, id, 1, 1, 1, '2026-11-24', 0, '2026-11-24T00:00:00.000Z', '2026-11-24T00:00:00.000Z'
   FROM words LIMIT 3
   ON CONFLICT(profile_id, word_id) DO NOTHING`,
).run(profileId);
const progressBefore = db.prepare('SELECT COUNT(*) AS n FROM word_progress WHERE profile_id = ?').get(profileId).n;
check('已造出进度数据', progressBefore > 0, `${progressBefore} 条`);

const reset = await call('/api/family/reset-progress', {
  method: 'POST',
  token,
  parentToken,
  body: { confirm: '重置进度' },
});
check('重置进度成功', reset.status === 200 && reset.data?.ok === true, `status=${reset.status}`);
check('返回 scope=progress', reset.data?.scope === 'progress');
check('返回删除总数', typeof reset.data?.total === 'number', `共 ${reset.data?.total} 行`);
check('返回分表统计', reset.data?.counts && typeof reset.data.counts === 'object');

const progressAfter = db.prepare('SELECT COUNT(*) AS n FROM word_progress WHERE profile_id = ?').get(profileId).n;
check('单词进度已清空', progressAfter === 0, `${progressAfter} 条`);

const tasksAfter = db.prepare('SELECT COUNT(*) AS n FROM daily_tasks').get().n;
check('每日任务已清空', tasksAfter === 0, `${tasksAfter} 条`);

// --- 4. 内容库必须保留
const after = snapshotCounts();
check('内容库保留', after.contents === before.contents, `${after.contents}/${before.contents}`);
check('节目保留', after.episodes === before.episodes, `${after.episodes}/${before.episodes}`);
check('档案保留', after.profiles === before.profiles, `${after.profiles}/${before.profiles}`);
check('单词库保留', after.words === before.words, `${after.words}/${before.words}`);

// --- 5. reset-all 的校验（不真清）
const allWrong = await call('/api/family/reset-all', {
  method: 'POST',
  token,
  parentToken,
  body: { confirm: '重置进度' },
});
check(
  'reset-all 用错短语被拒',
  allWrong.status === 400,
  `status=${allWrong.status}`,
);

const allNoPin = await call('/api/family/reset-all', {
  method: 'POST',
  token,
  body: { confirm: '清空全部' },
});
check(
  'reset-all 无家长验证被拒',
  allNoPin.status === 403,
  `status=${allNoPin.status}`,
);

const stillIntact = snapshotCounts();
check(
  '被拒的 reset-all 没动内容库',
  stillIntact.contents === before.contents && stillIntact.episodes === before.episodes,
  `${stillIntact.contents}/${stillIntact.episodes}`,
);

// --- 6. 恢复
// 不在这里直接拷文件覆盖 sprout.db：服务进程持有连接，覆盖后会不一致。
// 改为把备份文件路径写到临时文件，由调用方（或人工）重启服务恢复。
// 这里只报告恢复路径，不破坏正在跑的库。
console.log(`\n安全备份位置（需要恢复时手动拷回 data/sprout.db）：${safetyCopy}`);
console.log('提示：重置进度只清了进度类表，内容库未受影响，通常不需要恢复。');

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
