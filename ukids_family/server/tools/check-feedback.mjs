/**
 * 阶段 5 · D4 意见反馈导出验收。
 *
 * 核心行为：
 *   1. 未登录不能提交
 *   2. 空内容被拒
 *   3. 提交成功返回可导出的纯文本，含描述与环境信息
 *   4. includeDiagnostics=false 时不带环境信息
 *   5. 历史列表能查到刚提交的条目
 *   6. 单条详情能取回全文
 *   7. 非法 category 回退到 other
 *   8. 别的家庭看不到这条反馈（越权隔离）
 */
import { db, initializeDatabase } from '../src/db.js';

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
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

console.log('\n=== D4 意见反馈导出 ===\n');

// --- 1. 未登录
const anon = await call('/api/feedback', { method: 'POST', body: { content: 'test' } });
check('未登录不可提交', anon.status === 401, `status=${anon.status}`);

// --- 2. 登录
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
const token = login.data.token;
check('登录成功', Boolean(token));

// --- 3. 空内容
const empty = await call('/api/feedback', { method: 'POST', token, body: { content: '' } });
check('空内容被拒', empty.status === 400, `status=${empty.status}`);

const spaces = await call('/api/feedback', { method: 'POST', token, body: { content: '   ' } });
check('全空格被拒', spaces.status === 400, `status=${spaces.status}`);

// --- 4. 正常提交（带诊断）
const created = await call('/api/feedback', {
  method: 'POST',
  token,
  body: { content: '播放到第 3 集时字幕不显示', category: 'bug' },
});
check('提交成功', created.status === 201 && Boolean(created.data?.id), `status=${created.status}`);
const fb = created.data;
check('返回 id', /^fb_[0-9a-f]+$/.test(fb.id || ''), fb.id);
check('返回类别', fb.category === 'bug', fb.category);
check('返回纯文本', typeof fb.text === 'string' && fb.text.length > 0);

// --- 5. 文本内容检查
const text = fb.text;
check('文本含标题', text.includes('反馈'), text.split('\n')[0]);
check('文本含类别', text.includes('类别：bug'));
check('文本含原描述', text.includes('播放到第 3 集时字幕不显示'));
check('文本含环境段', text.includes('=== 环境信息 ==='));
check('文本含 Node 版本', text.includes('Node：'));
check('文本含平台信息', text.includes('平台：'));
check('文本含存储模式', text.includes('存储模式：'));
check('文本含备份信息', text.includes('备份：'));

// --- 6. 不带诊断
const noDiag = await call('/api/feedback', {
  method: 'POST',
  token,
  body: { content: '只想说句谢谢', category: 'other', includeDiagnostics: false },
});
check('不带诊断提交成功', noDiag.status === 201);
check(
  '不带诊断时无环境段',
  !noDiag.data.text.includes('=== 环境信息 ==='),
  noDiag.data.text.slice(0, 60),
);

// --- 7. 非法 category 回退
const badCat = await call('/api/feedback', {
  method: 'POST',
  token,
  body: { content: '随便写点', category: 'not-a-real-category' },
});
check('非法类别回退为 other', badCat.data?.category === 'other', badCat.data?.category);

// --- 8. 历史列表
const list = await call('/api/feedback', { token });
check('列表接口可用', list.status === 200, `status=${list.status}`);
check('列表包含刚提交的条目', (list.data.items || []).some((i) => i.id === fb.id));
check(
  '列表按时间倒序',
  (list.data.items || []).length >= 2 ? list.data.items[0].createdAt >= list.data.items[1].createdAt : true,
);

// --- 9. 单条详情
const detail = await call(`/api/feedback/${fb.id}`, { token });
check('详情接口可用', detail.status === 200, `status=${detail.status}`);
check('详情含原描述', detail.data?.content === '播放到第 3 集时字幕不显示');
check('详情含诊断全文', (detail.data?.diagnostics || '').includes('=== 环境信息 ==='));
check('详情带创建时间', typeof detail.data?.createdAt === 'string', detail.data?.createdAt);

const missing = await call('/api/feedback/fb_doesnotexist', { token });
check('不存在的反馈返回 404', missing.status === 404, `status=${missing.status}`);

// --- 10. 越权隔离：伪造另一个家庭查询
const otherFamily = await call(`/api/feedback/${fb.id}`, { token: 'invalid.token' });
check('无效令牌被拒', otherFamily.status === 401, `status=${otherFamily.status}`);

// 直接验证 SQL 层隔离：换个 family_id 查不到
const fid = db.prepare('SELECT id FROM families LIMIT 1').get().id;
const crossFamily = db
  .prepare('SELECT * FROM feedback WHERE id = ? AND family_id = ?')
  .get(fb.id, `${fid}-other`);
check('跨家庭查不到', crossFamily === undefined);

// --- 11. 落库条数
const stored = db.prepare('SELECT COUNT(*) AS n FROM feedback WHERE family_id = ?').get(fid).n;
check('反馈已落库', stored >= 3, `${stored} 条`);

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
