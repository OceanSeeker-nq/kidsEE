/**
 * 成长币发放验收（修复 P0）。
 *
 * 背景：addCoins 定义了但全项目零调用，孩子学完一天币还是 0，
 * 扭蛋机永久禁用 —— A1/A2 等于没做。
 *
 * 验收：
 *   1. 完成单个任务得 3 币 + 10 经验
 *   2. 同一任务重复完成不重复给币
 *   3. 每日计划全部完成只加经验，**不额外给币**（与官方对齐）
 *   4. 徽章解锁得 5 币
 *   5. 完成一天后余额足够抽一次扭蛋（≥10 币）
 *   6. coin_ledger 有正确记账
 */
import { db, initializeDatabase } from '../src/db.js';
import { logicalDate } from '../src/time.js';
import * as learning from '../src/learning.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：没有内容就生成不出任务，后面的断言会直接崩
guardContent('成长币发放');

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

const PROFILE = 'child_duoduo';

function coinsOf(profileId) {
  const row = db.prepare('SELECT coins FROM growth_house WHERE profile_id = ?').get(profileId);
  return row?.coins ?? 0;
}

function expOf(profileId) {
  const row = db.prepare('SELECT tree_exp FROM growth_house WHERE profile_id = ?').get(profileId);
  return row?.tree_exp ?? 0;
}

/** 清空今天的币/经验流水，让测试可重复跑。 */
function resetToday() {
  const today = logicalDate();
  db.prepare("DELETE FROM coin_ledger WHERE profile_id = ? AND ref_id LIKE ?").run(PROFILE, `${today}::%`);
  db.prepare('UPDATE growth_house SET coins = 0, tree_exp = 0, tree_level = 1 WHERE profile_id = ?').run(PROFILE);
}

console.log('\n=== 成长币发放（修复 P0） ===\n');

resetToday();

// --- 1. 找今天的一个任务
const plan = db
  .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
  .get(PROFILE, logicalDate());

if (!plan) {
  console.log('  今天还没有计划，先生成一个…');
  const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(PROFILE);
  learning.getPlan(profile, logicalDate());
}

const plan2 = db
  .prepare('SELECT * FROM daily_plans WHERE profile_id = ? AND plan_date = ?')
  .get(PROFILE, logicalDate());
check('今天有计划', Boolean(plan2), plan2?.id);

const tasks = db.prepare('SELECT * FROM daily_tasks WHERE plan_id = ?').all(plan2.id);
check('计划下有任务', tasks.length > 0, `${tasks.length} 个`);

// 先重置今天的任务状态，保证能完整跑一遍
db.prepare("UPDATE daily_tasks SET status = 'pending', completed_at = NULL, star_awarded = 0 WHERE plan_id = ?").run(
  plan2.id,
);
db.prepare('UPDATE daily_plans SET status = ?, completed_at = NULL, rewarded = 0 WHERE id = ?').run(
  'pending',
  plan2.id,
);

const before = coinsOf(PROFILE);
check('起始币为 0', before === 0, `${before}`);
const beforeExp = expOf(PROFILE);

// --- 2. 完成第一个任务
const t1 = tasks[0];
learning.markTaskCompleted(t1.id, 'test');
const afterOne = coinsOf(PROFILE);
const afterOneExp = expOf(PROFILE);
check('完成 1 个任务得 3 币', afterOne === before + 3, `${before} -> ${afterOne}`);
check('完成 1 个任务得 10 经验', afterOneExp === beforeExp + 10, `${beforeExp} -> ${afterOneExp}`);

// --- 3. 重复完成不重复给
learning.markTaskCompleted(t1.id, 'test');
const afterDup = coinsOf(PROFILE);
check('重复完成不重复给币', afterDup === afterOne, `${afterOne} -> ${afterDup}`);

// --- 4. 完成其余任务
for (const t of tasks.slice(1)) {
  learning.markTaskCompleted(t.id, 'test');
}
const afterAll = coinsOf(PROFILE);
const taskCoins = tasks.length * 3;
check(
  `完成全部 ${tasks.length} 个任务得 ${taskCoins} 币`,
  afterAll === taskCoins,
  `${afterAll}（任务 ${tasks.length}×3）`,
);

// --- 5. 计划完成（只加经验，不发币）
const planRow = db.prepare('SELECT * FROM daily_plans WHERE id = ?').get(plan2.id);
check('计划状态为已完成', planRow.status === 'completed', planRow.status);
check('计划已标记 rewarded', planRow.rewarded === 1, `${planRow.rewarded}`);

// 官方播放表：每条内容固定 3 金币，计划全部完成不额外给币
const expectedTotal = tasks.length * 3;
check(
  '只有任务币，无计划奖励',
  afterAll === expectedTotal,
  `${afterAll}（任务 ${tasks.length}×3 = ${expectedTotal}）`,
);

// --- 6. 余额足够抽扭蛋
check('完成一天后能抽扭蛋（≥10 币）', afterAll >= 10, `${afterAll} 币`);

// --- 7. 记账正确
const ledger = db
  .prepare("SELECT reason, SUM(amount) AS total, COUNT(*) AS n FROM coin_ledger WHERE profile_id = ? AND reason LIKE 'coin_%' GROUP BY reason")
  .all(PROFILE);
const byReason = Object.fromEntries(ledger.map((r) => [r.reason, Number(r.total)]));
check('coin_task 记账存在', (byReason.coin_task || 0) >= 3, `${byReason.coin_task || 0}`);
check(
  'coin_daily_plan 不再发币',
  (byReason.coin_daily_plan || 0) === 0,
  `${byReason.coin_daily_plan || 0}`,
);

// --- 8. 徽章奖励
const beforeBadge = coinsOf(PROFILE);
const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(PROFILE);
// 用必然满足条件的 stats 触发徽章（first_task 要求 totalTasksDone>=1）
const growth = await import('../src/growth.js');
const earned = growth.checkAutoBadges(profile, {
  totalTasksDone: 999,
  streak: 999,
  masteredWords: 999,
  recordings: 999,
});
const afterBadge = coinsOf(PROFILE);
if (earned.length > 0) {
  check(
    `解锁 ${earned.length} 个徽章得 ${earned.length * 5} 币`,
    afterBadge === beforeBadge + earned.length * 5,
    `${beforeBadge} -> ${afterBadge}`,
  );
  // 重复检查不重复给
  growth.checkAutoBadges(profile, { totalTasksDone: 999, streak: 999, masteredWords: 999, recordings: 999 });
  check('重复检查徽章不重复给币', coinsOf(PROFILE) === afterBadge, `${coinsOf(PROFILE)}`);
} else {
  check('徽章已全部解锁（无新增）', true, '跳过金额校验');
}

console.log(`\n最终余额：${coinsOf(PROFILE)} 币 / ${expOf(PROFILE)} 经验`);
console.log(`${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
