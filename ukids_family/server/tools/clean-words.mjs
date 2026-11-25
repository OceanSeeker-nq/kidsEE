/**
 * 清理词库脏数据。
 *
 * 审计发现三个问题：
 *   1. **38 个在架词没有 word_levels 记录** → 按级别筛选时不可达
 *   2. **55 个测试垃圾词**（`zz-test-word`）→ check-stage1.mjs 每次跑留一批
 *   3. 归档词来源混杂，难以分辨
 *
 * 处理：
 *   - 测试词（text 含 `zz-test` 或 `test-word`）→ 直接删除
 *   - 缺 word_levels 的词 → 按 words.level_id 补一条记录
 *   - 顺便让 check-stage1 以后不再污染（见脚本末尾说明）
 *
 * 用法：
 *   node tools/clean-words.mjs            # 预览
 *   node tools/clean-words.mjs --apply    # 执行
 */
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
initializeDatabase();
const log = (...a) => console.log(...a);
const now = nowIso();

/* ---------------- 1. 测试垃圾词 ---------------- */

const junk = db
  .prepare(
    `SELECT id, text, status FROM words
     WHERE LOWER(text) LIKE '%zz-test%'
        OR LOWER(text) LIKE '%test-word%'
        OR LOWER(text) LIKE 'zz-%'`,
  )
  .all();

log(`=== 1. 测试垃圾词：${junk.length} 个 ===`);
for (const j of junk.slice(0, 10)) log(`  ${j.id.padEnd(26)} ${j.text} (${j.status})`);
if (junk.length > 10) log(`  ... 共 ${junk.length} 条`);

/* ---------------- 2. 缺 word_levels 的在架词 ---------------- */

const noLevels = db
  .prepare(
    `SELECT w.id, w.text, w.level_id FROM words w
     WHERE w.status = 'active' AND w.level_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id)`,
  )
  .all();

log(`\n=== 2. 缺 word_levels 记录的在架词：${noLevels.length} 个 ===`);
for (const w of noLevels) log(`  ${w.id.padEnd(26)} ${w.text} (level ${w.level_id})`);

/* ---------------- 3. 归档词构成 ---------------- */

const archived = db.prepare("SELECT id, text FROM words WHERE status='archived'").all();
const archivedJunk = archived.filter((a) => /zz-test|test-word|^zz-/i.test(a.text));
const archivedDemo = archived.filter((a) => !/zz-test|test-word|^zz-/i.test(a.text));
log(`\n=== 3. 归档词 ${archived.length} 个（测试垃圾 ${archivedJunk.length}，正常去重归档 ${archivedDemo.length}）===`);

/* ---------------- 执行 ---------------- */

if (!APPLY) {
  log('\n预览。执行：node tools/clean-words.mjs --apply');
  log('\n将要做的：');
  log(`  · 删除 ${junk.length} 个测试词（连带 word_progress / word_favorites / word_levels）`);
  log(`  · 给 ${noLevels.length} 个词补一条 word_levels 记录`);
  process.exit(0);
}

db.exec('BEGIN');
try {
  // 删测试词：先删关联，再删词
  let deleted = 0;
  for (const j of junk) {
    db.prepare('DELETE FROM word_levels WHERE word_id = ?').run(j.id);
    db.prepare('DELETE FROM word_progress WHERE word_id = ?').run(j.id);
    db.prepare('DELETE FROM word_favorites WHERE word_id = ?').run(j.id);
    const r = db.prepare('DELETE FROM words WHERE id = ?').run(j.id);
    deleted += r.changes;
  }

  // 补 word_levels
  const ins = db.prepare('INSERT OR IGNORE INTO word_levels (word_id, level_id) VALUES (?, ?)');
  let added = 0;
  for (const w of noLevels) {
    const r = ins.run(w.id, w.level_id);
    added += r.changes;
  }

  db.exec('COMMIT');
  log(`\n已删除 ${deleted} 个测试词，补了 ${added} 条 word_levels 记录。`);
} catch (e) {
  db.exec('ROLLBACK');
  console.error('失败已回滚：', e.message);
  process.exit(1);
}

/* ---------------- 结果 ---------------- */

log('\n=== 清理后 ===');
const active = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n;
const arch = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='archived'").get().n;
const noLv = db
  .prepare(
    "SELECT COUNT(1) AS n FROM words w WHERE w.status='active' AND NOT EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id=w.id)",
  )
  .get().n;
const relations = db.prepare('SELECT COUNT(1) AS n FROM word_levels').get().n;
log(`  在架词 ${active}，归档词 ${arch}`);
log(`  word_levels 关系 ${relations}`);
log(`  没有阶段归属的在架词：${noLv}`);

log('\n⚠ 提醒：check-stage1.mjs 每次跑都会新建测试词。');
log('  要根治，需在那个脚本末尾加清理，或改用固定 id + 结束删除。');
