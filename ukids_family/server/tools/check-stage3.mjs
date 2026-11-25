/**
 * 阶段 3 验收：成长小屋 + 徽章 + 启蒙报告
 */
import { db, initializeDatabase } from '../src/db.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，没导入资源时跳过（视为通过）
guardContent('扭蛋/装饰/报告');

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

// 清一下这个孩子的成长数据，保证可重复
db.prepare('DELETE FROM growth_house WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM coin_ledger WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM profile_badges WHERE profile_id = ?').run(profileId);

// 重要：同时把今天的任务重置为未完成。
// 否则重跑时任务已经是 completed 状态，markTaskCompleted
// 会走 else 分支，不加经验也不发币，测试就会误报。
db.prepare(
  `UPDATE daily_tasks SET status = 'pending', completed_at = NULL,
     completed_by = NULL, star_awarded = 0, progress_sec = 0
   WHERE plan_id IN (SELECT id FROM daily_plans WHERE profile_id = ?)`,
).run(profileId);
db.prepare(
  `UPDATE daily_plans SET status = 'pending', completed_at = NULL, rewarded = 0
   WHERE profile_id = ?`,
).run(profileId);

// ============ 1. 成长小屋 ============
console.log('== 1. 成长小屋 ==');

const house0 = await call(`/api/profiles/${profileId}/house`, { token });
check('小屋可读', house0.status === 200);
check('初始等级 1', house0.data.treeLevel === 1, String(house0.data.treeLevel));
check('初始经验 0', house0.data.treeExp === 0);
check('有徽章定义', Array.isArray(house0.data.badges) && house0.data.badges.length >= 8,
  `${house0.data.badges?.length} 个`);

// ============ 2. 任务得经验 ============
console.log('\n== 2. 完成任务得经验 ==');

// 找今天的计划任务
const home = await call(`/api/profiles/${profileId}/home`, { token });
const tasks = home.data.plan.tasks.filter((t) => !t.done);
check('有可完成任务', tasks.length > 0, `${tasks.length} 个`);

if (tasks.length > 0) {
  await call(`/api/tasks/${tasks[0].id}/complete`, {
    method: 'POST',
    token,
    parentToken: pt,
  });
  const house1 = await call(`/api/profiles/${profileId}/house`, { token });
  check('完成任务 +10 经验', house1.data.treeExp === 10, `exp=${house1.data.treeExp}`);
  check('经验进度 10%', house1.data.progressPct === 10, `${house1.data.progressPct}%`);
}

// ============ 3. 徽章自动授予 ============
console.log('\n== 3. 徽章 ==');

const badgeCheck = await call(`/api/profiles/${profileId}/badges/check`, {
  method: 'POST',
  token,
  body: { profileId },
});
check('徽章检查可调用', badgeCheck.status === 200);

// 注意：修复后任务完成时就会立即发徽章（不再等到进成长小屋才检查），
// 所以这里检查时徽章可能已经被授予了。
// 判定标准改为“徽章已获得”，而不是“本次检查新授予”。
const rewardsNow = badgeCheck.data.awarded || [];
const badgesAfter = await call(`/api/profiles/${profileId}/badges`, { token });
const firstBadgeNow = badgesAfter.data.items?.find((b) => b.code === 'first_task');
check(
  '完成首个任务得「第一步」徽章',
  rewardsNow.some((b) => b.code === 'first_task') || firstBadgeNow?.earned === true,
  rewardsNow.length ? `本次授予: ${rewardsNow.map((b) => b.code).join(',')}` : '已在任务完成时授予',
);

const badges = await call(`/api/profiles/${profileId}/badges`, { token });
check('徽章列表可读', badges.status === 200);
const firstBadge = badges.data.items?.find((b) => b.code === 'first_task');
check('「第一步」已标记获得', firstBadge?.earned === true);

// 幂等
const again = await call(`/api/profiles/${profileId}/badges/check`, {
  method: 'POST',
  token,
  body: { profileId },
});
check('重复检查不重复授予',
  !again.data.awarded?.some((b) => b.code === 'first_task'),
  `awarded=${again.data.awarded?.length || 0}`);

// ============ 4. 启蒙报告 ============
console.log('\n== 4. 启蒙报告 ==');

const learning = await call(`/api/profiles/${profileId}/report/learning`, { token });
check('启蒙报告可读', learning.status === 200);
check('含今日数据', learning.data.today?.date != null, learning.data.today?.date);
check('含词汇统计', typeof learning.data.words?.mastered === 'number',
  `mastered=${learning.data.words?.mastered}`);
check('含开口统计', typeof learning.data.speaking?.total === 'number',
  `total=${learning.data.speaking?.total}`);
check('含 7 天趋势', learning.data.week?.days?.length === 7,
  `${learning.data.week?.days?.length} 天`);

const trend = await call(`/api/profiles/${profileId}/report/learning/trend?days=14`, { token });
check('趋势支持自定义天数', trend.data.days?.length === 14, `${trend.data.days?.length} 天`);

const daily = await call(`/api/profiles/${profileId}/report/learning/daily`, { token });
check('单日报表可读', daily.status === 200 && daily.data.date != null, daily.data.date);

// ============ 5. 管理端徽章 ============
console.log('\n== 5. 管理端徽章 ==');

const adminBadges = await call('/api/admin/badges', { token, parentToken: pt });
check('管理端徽章列表', adminBadges.status === 200, `${adminBadges.data.items?.length} 个`);

const created = await call('/api/admin/badges', {
  method: 'POST',
  token,
  parentToken: pt,
  body: { title: '测试徽章', code: 'test_badge', icon: '🧪' },
});
check('创建徽章', created.status === 201, created.data?.title);

const noTitle = await call('/api/admin/badges', {
  method: 'POST',
  token,
  parentToken: pt,
  body: {},
});
check('空标题被拒', noTitle.status === 400);

// 清理
db.prepare("DELETE FROM badges WHERE code = 'test_badge'").run();
db.prepare('DELETE FROM growth_house WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM coin_ledger WHERE profile_id = ?').run(profileId);
db.prepare('DELETE FROM profile_badges WHERE profile_id = ?').run(profileId);
console.log('\n  (测试数据已清理)');

console.log(`\n${'='.repeat(50)}`);
console.log(`${pass}/${pass + fail} checks passed`);
process.exit(fail > 0 ? 1 : 0);
