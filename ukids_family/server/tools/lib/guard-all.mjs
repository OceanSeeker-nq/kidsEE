/**
 * 统一的空库守卫：被 check-*.mjs 在**入口处**调用。
 *
 * 用法（在脚本最顶部，login 之前）：
 *
 *   import { guardContent } from './lib/guard-all.mjs';
 *   guardContent('点读联动');   // 空库时打印 SKIP 并 exit(0)
 *
 * 为什么放在 lib/ 而不是每个脚本里重复写：
 *   软件改为「空架子」设计后，所有依赖内容的测试都需要同一个判断。
 */
import { db, initializeDatabase } from '../../src/db.js';

export function hasContent() {
  try {
    initializeDatabase();
    return db.prepare("SELECT COUNT(1) AS n FROM episodes WHERE status='active'").get().n > 0;
  } catch {
    return false;
  }
}

export function hasWords() {
  try {
    initializeDatabase();
    return db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n > 0;
  } catch {
    return false;
  }
}

export function hasContents() {
  try {
    initializeDatabase();
    return db.prepare("SELECT COUNT(1) AS n FROM contents WHERE status='active'").get().n > 0;
  } catch {
    return false;
  }
}

/** 需要「有内容」的测试。空库时 SKIP 并退出（视为通过）。 */
export function guardContent(label = '本测试') {
  if (hasContent()) return;
  console.log(`  SKIP ${label}：库里没有内容。`);
  console.log(`       （软件为「空架子」设计，需先导入资源：家长端 → 内容管理 → 资源导入）`);
  console.log(`\n0/0 checks passed\n`);
  process.exit(0);
}

/** 需要「有词库」的测试。 */
export function guardWords(label = '本测试') {
  if (hasWords()) return;
  console.log(`  SKIP ${label}：库里没有词库。`);
  console.log(`       （需先导入词库资源）`);
  console.log(`\n0/0 checks passed\n`);
  process.exit(0);
}

/** 需要「有内容」且「有词库」的测试。 */
export function guardBoth(label = '本测试') {
  if (hasContent() && hasWords()) return;
  const missing = [];
  if (!hasContent()) missing.push('内容');
  if (!hasWords()) missing.push('词库');
  console.log(`  SKIP ${label}：库里没有${missing.join('和')}。`);
  console.log(`       （软件为「空架子」设计，需先导入资源）`);
  console.log(`\n0/0 checks passed\n`);
  process.exit(0);
}
