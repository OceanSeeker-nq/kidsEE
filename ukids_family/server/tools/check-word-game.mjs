/**
 * 单词游戏结算测试（P0）。
 *
 * 覆盖审计发现的盲区：奖励是否真的发、是否防重、正确率门槛是否正确。
 * 直接调服务层，不依赖正在运行的 HTTP 服务，与其他 check-*.mjs 保持一致。
 */
import { db, initializeDatabase } from '../src/db.js';
import { logicalDate } from '../src/time.js';
import * as growth from '../src/growth.js';

initializeDatabase();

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
const family = db.prepare('SELECT id FROM families LIMIT 1').get();
const profile = db.prepare('SELECT * FROM profiles WHERE id = ?').get(PROFILE);

if (!profile) {
  console.log(`  SKIP 找不到演示孩子 ${PROFILE}，先跑一次服务初始化`);
  process.exit(0);
}

function resetToday() {
  const today = logicalDate();
  db.prepare('DELETE FROM coin_ledger WHERE profile_id = ? AND ref_id LIKE ?').run(
    PROFILE,
    `${today}::word_game_%`,
  );
  db.prepare('UPDATE growth_house SET coins = 0 WHERE profile_id = ?').run(PROFILE);
}

function coinsNow() {
  return db.prepare('SELECT coins FROM growth_house WHERE profile_id = ?').get(PROFILE)?.coins ?? 0;
}

console.log('=== 单词游戏（P0） ===');

// 1. 全对 → 5 币
resetToday();
const before = coinsNow();
const perfect = growth.grantGameCoins(PROFILE, 8, 8);
check('全对给 5 币', perfect.coinsGained === 5, `实际 ${perfect.coinsGained}`);
check('档位 perfect', perfect.tier === 'perfect', perfect.tier);
check('余额真的增加', coinsNow() === before + 5, `${before} -> ${coinsNow()}`);

// 2. 同一天重复提交同档 → 余额不再增长（addCoins 内部去重）
const coinsBeforeRepeat = coinsNow();
growth.grantGameCoins(PROFILE, 8, 8);
check(
  '重复提交不增加余额',
  coinsNow() === coinsBeforeRepeat,
  `${coinsBeforeRepeat} -> ${coinsNow()}`,
);

// 3. 70% 及格线 → 3 币（不同档位，可再拿一次）
const meet = growth.grantGameCoins(PROFILE, 6, 8);
check('75% 给 3 币', meet.coinsGained === 3, `实际 ${meet.coinsGained}`);
check('档位 pass', meet.tier === 'pass', meet.tier);

// 4. 不足 70% → 0 币
const low = growth.grantGameCoins(PROFILE, 3, 8);
check('37.5% 不给币', low.coinsGained === 0, `实际 ${low.coinsGained}`);
check('档位 none', low.tier === 'none', low.tier);

// 5. 记账正确
const ledger = db
  .prepare('SELECT COUNT(1) AS n FROM coin_ledger WHERE profile_id = ? AND ref_id LIKE ?')
  .get(PROFILE, `${logicalDate()}::word_game_%`);
check('coin_ledger 只记了两笔', ledger.n === 2, `实际 ${ledger.n}`);

// 6. 边界：0 题、负数
const zero = growth.grantGameCoins(PROFILE, 0, 8);
check('0 题不给币', zero.coinsGained === 0);
const neg = growth.grantGameCoins(PROFILE, -5, 8);
check('负数被当成 0', neg.coinsGained === 0);

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail === 0 ? 0 : 1);
