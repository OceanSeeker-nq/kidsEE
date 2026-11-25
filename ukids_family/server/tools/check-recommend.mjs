/**
 * 听听推荐测试（P2）。
 *
 * 台账说得直白：原来的 `_loadRelatedAudio` 只是「按级别排序取第一条」，
 * 不是推荐。这里验证新打分函数的几个关键性质。
 */
import { db, initializeDatabase } from '../src/db.js';
import { recommendAudio } from '../src/recommend.js';
import { guardContent } from './lib/guard-all.mjs';

initializeDatabase();

// 空库守卫：软件为「空架子」设计，未导入资源时跳过而非失败
guardContent('听听推荐');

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

const profile = db
  .prepare('SELECT * FROM profiles ORDER BY id LIMIT 1')
  .get();

if (!profile) {
  console.log('  SKIP 没有演示孩子');
  process.exit(0);
}

console.log('=== 听听推荐（P2） ===');

const result = recommendAudio(profile, 5, null);
check('返回数组', Array.isArray(result), `类型 ${typeof result}`);
check('有推荐结果', result.length > 0, `共 ${result.length} 条`);
check('不超过 limit', result.length <= 5, `${result.length} 条`);

if (result.length > 0) {
  const ids = result.map((r) => r.id);
  check('结果不重复', new Set(ids).size === ids.length, ids.join(', '));
  check('每条带推荐理由', result.every((r) => typeof r.reason === 'string' && r.reason.length > 0));
  check('每条带分数', result.every((r) => typeof r.score === 'number'));

  // 分数递减
  let sorted = true;
  for (let i = 1; i < result.length; i++) {
    if (result[i - 1].score < result[i].score) sorted = false;
  }
  check('按分数降序', sorted);

  // 排除指定内容
  const excluded = recommendAudio(profile, 5, result[0].id);
  check(
    'exclude 生效（推荐里不含自己）',
    !excluded.some((r) => r.id === result[0].id),
    `排除 ${result[0].id}`,
  );
}

// 空 limit 下限
const tiny = recommendAudio(profile, 0, null);
check('limit=0 时至少返回 1 条', tiny.length >= 1, `${tiny.length} 条`);

console.log(`\n${pass}/${pass + fail} checks passed`);
process.exit(fail === 0 ? 0 : 1);
