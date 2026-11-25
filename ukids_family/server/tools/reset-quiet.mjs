/**
 * 清掉所有孩子的禁播时段。
 *
 * 为什么需要：测试会在深夜跑（禁播窗口 21:00–07:00 内），
 * 播放相关测试会因 QUIET_HOURS 全部失败。
 */
import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const r = db
  .prepare(
    `UPDATE quota_rules SET quiet_start = NULL, quiet_end = NULL,
      weekday_quiet_start = NULL, weekday_quiet_end = NULL,
      weekend_quiet_start = NULL, weekend_quiet_end = NULL`,
  )
  .run();
console.log('cleared quiet hours for', r.changes, 'rules');

for (const row of db.prepare('SELECT profile_id, media_type, quiet_start, quiet_end FROM quota_rules').all()) {
  console.log(`  ${row.profile_id} ${row.media_type}: ${row.quiet_start ?? '-'}~${row.quiet_end ?? '-'}`);
}
