/**
 * 清空所有「资源类」数据，让软件回归「空架子」。
 *
 * ## 保留（账号与骨架）
 *   families / users / profiles / levels / badges / decorations
 *   settings / quota_rules / quota_usage / profile_settings / devices
 *   growth_house（孩子等级、币、树）
 *
 * ## 清空（内容与使用痕迹）
 *   内容：contents / episodes / episode_media / episode_subtitles
 *         seasons / collections / collection_items / courses / course_steps
 *         official_schedule / plan_templates / plan_template_items
 *   词库：words / word_levels / word_progress / word_favorites
 *   学情：daily_plans / daily_tasks / history / watch_progress / content_progress
 *         course_progress / level_challenges / placement_results
 *         recordings / dubbing_works / star_ledger / coin_ledger
 *         profile_badges / profile_decorations / gacha_pulls
 *   其他：playlists / playlist_items / content_restrictions / play_sessions
 *         quota_overrides / favorites / feedback / audit_log
 *
 * ## 安全
 *   - **先备份**到 data/backups/（VACUUM INTO）
 *   - 默认 dry-run，加 --apply 才执行
 *   - 整个清库在一个事务里，失败全回滚
 *
 * 用法：
 *   node tools/wipe-resources.mjs            # 预览
 *   node tools/wipe-resources.mjs --apply    # 执行
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, initializeDatabase } from '../src/db.js';
import { DATA_DIR, MEDIA_DIR, UPLOAD_DIR } from '../src/config.js';

const APPLY = process.argv.includes('--apply');
const KEEP_FILES = process.argv.includes('--keep-files');

initializeDatabase();
const log = (...a) => console.log(...a);
const now = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);

/** 清空顺序：先子表后主表，避免外键报错 */
const WIPE_ORDER = [
  // 学情与痕迹
  'star_ledger', 'coin_ledger', 'profile_badges', 'profile_decorations', 'gacha_pulls',
  'daily_tasks', 'daily_plans', 'history', 'watch_progress', 'content_progress',
  'course_progress', 'level_challenges', 'placement_results',
  'recordings', 'dubbing_works', 'play_sessions', 'quota_overrides',
  'favorites', 'content_restrictions', 'feedback', 'audit_log',
  // 编排
  'official_schedule', 'plan_template_items', 'plan_templates',
  // 组织
  'playlist_items', 'playlists',
  'collection_items', 'collections',
  'course_steps', 'courses',
  'seasons',
  // 内容
  'episode_subtitles', 'episode_media', 'episodes', 'contents',
  // 词库
  'word_progress', 'word_favorites', 'word_levels', 'words',
];

const KEEP = [
  'families', 'users', 'profiles', 'levels', 'badges', 'decorations',
  'settings', 'quota_rules', 'quota_usage', 'profile_settings', 'devices',
  'growth_house',
];

/* ---------------- 盘点 ---------------- */

const existing = new Set(
  db.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").all().map((r) => r.name),
);

const plan = [];
let totalRows = 0;
for (const t of WIPE_ORDER) {
  if (!existing.has(t)) continue;
  const n = db.prepare(`SELECT COUNT(1) AS n FROM "${t}"`).get().n;
  plan.push({ table: t, rows: n });
  totalRows += n;
}

log('=== 将清空 ===');
for (const p of plan) log(`  ${p.table.padEnd(24)} ${String(p.rows).padStart(6)} 行`);
log(`  ${'合计'.padEnd(24)} ${String(totalRows).padStart(6)} 行`);

log('\n=== 保留 ===');
for (const t of KEEP) {
  if (!existing.has(t)) continue;
  let n = 0;
  try { n = db.prepare(`SELECT COUNT(1) AS n FROM "${t}"`).get().n; } catch { n = -1; }
  log(`  ${t.padEnd(24)} ${String(n).padStart(6)} 行`);
}

/** 磁盘文件 */
function dirInfo(dir) {
  if (!fs.existsSync(dir)) return { exists: false, items: 0, bytes: 0 };
  let items = 0, bytes = 0;
  const walk = (d) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p);
      else { items++; try { bytes += fs.statSync(p).size; } catch {} }
    }
  };
  walk(dir);
  return { exists: true, items, bytes };
}

const mediaInfo = dirInfo(MEDIA_DIR);
const uploadInfo = dirInfo(UPLOAD_DIR);
log('\n=== 磁盘 ===');
log(`  媒体目录 ${MEDIA_DIR}: ${mediaInfo.items} 个文件, ${(mediaInfo.bytes / 1048576).toFixed(1)} MB`);
log(`  上传目录 ${UPLOAD_DIR}: ${uploadInfo.items} 个文件, ${(uploadInfo.bytes / 1048576).toFixed(1)} MB`);
log(`  处理: ${KEEP_FILES ? '保留文件（只清数据库）' : '一并清理（录音/配音/上传的媒体）'}`);

if (!APPLY) {
  log('\n预览模式。执行：node tools/wipe-resources.mjs --apply');
  log('      保留磁盘文件：node tools/wipe-resources.mjs --apply --keep-files');
  process.exit(0);
}

/* ---------------- 备份 ---------------- */

const backupDir = path.join(DATA_DIR, 'backups');
fs.mkdirSync(backupDir, { recursive: true });
const backupFile = path.join(backupDir, `before-wipe-${now}.db`);

try {
  db.exec(`VACUUM INTO '${backupFile.replace(/'/g, "''")}'`);
  const size = fs.statSync(backupFile).size;
  log(`\n✓ 已备份到 ${backupFile}  (${(size / 1048576).toFixed(2)} MB)`);
} catch (e) {
  console.error(`备份失败，中止：${e.message}`);
  process.exit(1);
}

/* ---------------- 执行 ---------------- */

db.exec('PRAGMA foreign_keys = OFF');
db.exec('BEGIN');
try {
  for (const p of plan) {
    if (p.rows === 0) continue;
    const r = db.prepare(`DELETE FROM "${p.table}"`).run();
    log(`  删除 ${p.table.padEnd(24)} ${r.changes} 行`);
  }
  db.exec('COMMIT');
} catch (e) {
  db.exec('ROLLBACK');
  console.error('清库失败，已回滚：', e.message);
  process.exit(1);
} finally {
  db.exec('PRAGMA foreign_keys = ON');
}

/* ---------------- 文件 ---------------- */

if (!KEEP_FILES) {
  const cleanDir = (dir, label) => {
    if (!fs.existsSync(dir)) return;
    let n = 0;
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      // 保留目录本身，清内容
      if (e.name === 'subtitle' || e.name === 'subtitles' || e.name === 'images' || e.name === 'uploads') {
        // 这几个是子目录，递归清
      }
      const p = path.join(dir, e.name);
      try {
        fs.rmSync(p, { recursive: true, force: true });
        n++;
      } catch {}
    }
    log(`  清理 ${label}: ${n} 项`);
  };

  log('\n=== 清理磁盘 ===');
  // uploads 下的 recordings / dubbing / images / subtitles
  for (const sub of ['recordings', 'dubbing', 'images', 'subtitles']) {
    const d = path.join(UPLOAD_DIR, sub);
    if (fs.existsSync(d)) {
      const n = fs.readdirSync(d).length;
      fs.rmSync(d, { recursive: true, force: true });
      fs.mkdirSync(d, { recursive: true });
      log(`  ${sub}: ${n} 个文件`);
    }
  }
  // media 下除 uploads 外的内容
  if (fs.existsSync(MEDIA_DIR)) {
    for (const e of fs.readdirSync(MEDIA_DIR, { withFileTypes: true })) {
      if (e.name === 'uploads') continue;
      fs.rmSync(path.join(MEDIA_DIR, e.name), { recursive: true, force: true });
      log(`  media/${e.name}`);
    }
  }
}

/* ---------------- 校验 ---------------- */

log('\n=== 清库后 ===');
const check = (label, sql) => log(`  ${label.padEnd(16)} ${db.prepare(sql).get().n}`);
check('内容', "SELECT COUNT(1) AS n FROM contents");
check('剧集', "SELECT COUNT(1) AS n FROM episodes");
check('词', "SELECT COUNT(1) AS n FROM words");
check('词-阶段', 'SELECT COUNT(1) AS n FROM word_levels');
check('排课', "SELECT COUNT(1) AS n FROM official_schedule");
check('每日计划', 'SELECT COUNT(1) AS n FROM daily_plans');
check('观看历史', 'SELECT COUNT(1) AS n FROM history');
check('家庭', 'SELECT COUNT(1) AS n FROM families');
check('孩子档案', 'SELECT COUNT(1) AS n FROM profiles');
check('级别', 'SELECT COUNT(1) AS n FROM levels');

log(`\n完成。如需恢复，用备份：${path.basename(backupFile)}`);
