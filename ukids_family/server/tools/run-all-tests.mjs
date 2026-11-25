import { execSync } from 'node:child_process';

const suites = [
  'check-stage3.mjs',
  'check-stage2.mjs',
  'check-collections.mjs',
  'check-seasons.mjs',
  'check-stages.mjs',
  'check-quiet.mjs',
  'check-stage1.mjs',
  'check-day-flow.mjs',
  'check-softlock.mjs',
  // 阶段 5：家庭与运维
  'check-revoke.mjs',
  'check-backup.mjs',
  'check-concurrent.mjs',
  'check-diagnostics.mjs',
  'check-feedback.mjs',
  'check-parents.mjs',
  'check-family-home.mjs',
  'check-placement.mjs',
  'check-point-words.mjs',
  'check-dubbing.mjs',
  'check-coins.mjs',
  'check-difficulty.mjs',
  // P0 单词游戏：奖励发放 / 防重 / 正确率门槛
  'check-word-game.mjs',
  // P2 听听推荐：去重 / 排除已推 / 分数降序
  'check-recommend.mjs',
  // check-gacha 之前漏在自动套件外，扭蛋/装饰的 25 项断言一直没被回归保护
  'check-gacha.mjs',
  // check-reset.mjs 会清空进度/录音/单词进度，导致后续跑 day-flow 等套件缺数据。
  // 它是破坏性测试，不放进自动套件，需要时单独跑：
  //   node tools/check-reset.mjs
];

function run(cmd) {
  try {
    return execSync(cmd, { encoding: 'utf8', stdio: 'pipe' });
  } catch (e) {
    return (e.stdout || '') + (e.stderr || '');
  }
}

console.log('=== 清理 ===');
console.log(run('node tools/reset-stages.mjs').split('\n').filter(Boolean).length, 'lines');
run('node tools/reset-quiet.mjs');

console.log('=== 重启服务 ===');
console.log(run('node tools/restart-verbose.mjs').trim());

console.log('\n=== 接口测试 ===');
let totalPassed = 0;
let failed = [];

for (const s of suites) {
  const out = run(`node tools/${s}`);
  const m = out.match(/(\d+)\/(\d+) checks passed/);
  if (m) {
    const passed = Number(m[1]);
    const total = Number(m[2]);
    totalPassed += passed;
    const ok = passed === total;
    if (!ok) failed.push(s);
    console.log(`  ${ok ? 'OK  ' : 'FAIL'} ${s.padEnd(26)} ${passed}/${total}`);
  } else {
    failed.push(s);
    console.log(`  FAIL ${s} (no summary)`);
    console.log(out.slice(-400));
  }
}

// smoke test
const smoke = run('npm test');
const sm = smoke.match(/(\d+) checks passed/);
if (sm) {
  totalPassed += Number(sm[1]);
  console.log(`  OK   npm test (smoke)          ${sm[1]}/${sm[1]}`);
} else {
  failed.push('npm test');
  console.log('  FAIL npm test');
}

console.log(`\n${'='.repeat(50)}`);
console.log(`接口测试合计：${totalPassed} 项通过`);
if (failed.length) {
  console.log('失败套件：', failed.join(', '));
  process.exit(1);
}
console.log('全部通过');
