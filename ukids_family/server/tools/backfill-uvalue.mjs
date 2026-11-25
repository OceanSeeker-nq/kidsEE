/**
 * 给所有缺 U 值的内容回填。已有文件来自早期版本，这里扩展为全量回填。
 *
 * U 值（难度值）由 difficulty.computeUValue 按级别/时长/语言/角色/年龄跨度算出。
 * 新导入的内容需要同步计算，否则 check-difficulty 会报「有内容没有 U 值」。
 *
 * 用法：
 *   node tools/backfill-uvalue.mjs            # 预览
 *   node tools/backfill-uvalue.mjs --apply    # 写入
 */
import { db, initializeDatabase } from '../src/db.js';
import { computeUValue } from '../src/difficulty.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
initializeDatabase();

const now = nowIso();

// 查 u_value 列是否存在
const cols = db.prepare('PRAGMA table_info(contents)').all().map((c) => c.name);
if (!cols.includes('u_value')) {
  console.error('contents 表没有 u_value 列，先跑一次服务初始化。');
  process.exit(1);
}

const rows = db
  .prepare(
    `SELECT c.id, c.title, c.level_id, c.language, c.content_role, c.age_min, c.age_max,
            (SELECT COALESCE(MAX(e.duration_sec), 0) FROM episodes e WHERE e.content_id = c.id) AS duration_sec
     FROM contents c
     WHERE c.status = 'active' AND (c.u_value IS NULL OR c.u_value = 0)`,
  )
  .all();

console.log(`缺 U 值的内容：${rows.length} 条`);
if (rows.length === 0) {
  console.log('无需回填。');
  process.exit(0);
}

for (const r of rows) {
  const { uValue } = computeUValue({
    levelId: r.level_id,
    durationSec: r.duration_sec,
    language: r.language,
    contentRole: r.content_role,
    ageMin: r.age_min,
    ageMax: r.age_max,
  });
  console.log(`  ${r.id.padEnd(28)} ${r.title.padEnd(22)} → U=${uValue}  (${r.duration_sec}s)`);
  if (APPLY) {
    db.prepare('UPDATE contents SET u_value = ?, updated_at = ? WHERE id = ?').run(uValue, now, r.id);
  }
}

if (!APPLY) {
  console.log('\n预览。执行：node tools/backfill-uvalue.mjs --apply');
} else {
  const left = db
    .prepare("SELECT COUNT(1) AS n FROM contents WHERE status='active' AND (u_value IS NULL OR u_value = 0)")
    .get().n;
  console.log(`\n已回填，剩余缺值：${left}`);
}
