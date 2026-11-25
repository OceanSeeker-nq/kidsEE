/**
 * 用全阶段播放表重建官方编排模板（24 个阶段）。
 *
 * 之前只用了 `P1-P4_每日播放表.csv`（330 行），漏掉了 P5–P24。
 * 全阶段表 `每日播放表_全阶段.csv`（1522 行）显示：
 *   - P1–P3 每天 3 集
 *   - P4–P24 每天 2 集
 *   - P12 只有 26 天（其余 30 天）
 *   - P21/P22 单日时长 52/57 分钟（高阶内容变长）
 *
 * 同时导出官方金币规则，供 gold-rules 对齐使用。
 *
 * 用法：
 *   node tools/sync-playback-full.mjs            # 预览
 *   node tools/sync-playback-full.mjs --apply    # 写入
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
initializeDatabase();
const log = (...a) => console.log(...a);
const now = nowIso();

function findRoot() {
  let dir = path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'));
  for (let i = 0; i < 6; i++) {
    if (fs.existsSync(path.join(dir, 'ukids_analysis'))) return dir;
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  return path.resolve(process.cwd(), '../..');
}

const CSV = path.join(findRoot(), 'ukids_analysis', 'out', 'playback', '每日播放表_全阶段.csv');
if (!fs.existsSync(CSV)) {
  console.error('找不到全阶段播放表:', CSV);
  process.exit(1);
}

function parseCsv(text) {
  const rows = []; let row = []; let field = ''; let q = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (q) { if (ch === '"') { if (text[i + 1] === '"') { field += '"'; i++; } else q = false; } else field += ch; }
    else if (ch === '"') q = true;
    else if (ch === ',') { row.push(field); field = ''; }
    else if (ch === '\n') { row.push(field); rows.push(row); row = []; field = ''; }
    else if (ch !== '\r') field += ch;
  }
  if (field || row.length) { row.push(field); rows.push(row); }
  return rows;
}

function objs(file) {
  const rows = parseCsv(fs.readFileSync(file, 'utf8'));
  const h = rows[0].map((x) => x.replace(/^\uFEFF/, '').trim());
  return rows.slice(1).filter((r) => r.length > 1).map((r) => {
    const o = {};
    h.forEach((k, i) => (o[k] = (r[i] ?? '').trim()));
    return o;
  });
}

const rows = objs(CSV);
log(`全阶段播放表：${rows.length} 行`);

/* ---------------- 聚合每个阶段的真实编排 ---------------- */

const phases = new Map();
for (const r of rows) {
  const code = r['阶段'];
  if (!code) continue;
  const day = Number(r['天']) || 0;
  const perDay = Number(r['当天内容数']) || 0;
  const mins = Number(r['当天总时长(分)']) || 0;
  const coins = Number(r['本条金币']) || 0;
  const words = Number(r['本条词数']) || 0;

  if (!phases.has(code)) {
    phases.set(code, { days: new Set(), perDay: new Map(), mins: new Map(), coins: [], wordsByDay: new Map() });
  }
  const p = phases.get(code);
  p.days.add(day);
  if (perDay > 0) p.perDay.set(day, perDay);
  if (mins > 0) p.mins.set(day, mins);
  if (coins > 0) p.coins.push(coins);
  p.wordsByDay.set(day, (p.wordsByDay.get(day) || 0) + words);
}

const levelByCode = new Map(
  db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
);

const plan = [];
for (const [code, p] of [...phases].sort((a, b) => Number(a[0].slice(1)) - Number(b[0].slice(1)))) {
  const dayCount = p.days.size;
  const perDayValues = [...p.perDay.values()];
  const avgPerDay = perDayValues.length
    ? Math.round(perDayValues.reduce((a, b) => a + b, 0) / perDayValues.length)
    : 2;
  const minValues = [...p.mins.values()];
  const avgDailyMin = minValues.length
    ? Math.round(minValues.reduce((a, b) => a + b, 0) / minValues.length)
    : 20;
  const coinValues = [...new Set(p.coins)];
  const avgCoinsPerItem = p.coins.length
    ? Math.round(p.coins.reduce((a, b) => a + b, 0) / p.coins.length)
    : 3;

  plan.push({
    code,
    levelId: levelByCode.get(code),
    dayCount,
    avgPerDay,
    avgDailyMin,
    // 单集时长 = 单日总时长 / 当天集数，夹到 3–15 分钟
    perEpisodeMin: Math.min(15, Math.max(3, Math.round(avgDailyMin / Math.max(1, avgPerDay)))),
    coinPerItem: coinValues.length === 1 ? coinValues[0] : avgCoinsPerItem,
    totalCoins: p.coins.reduce((a, b) => a + b, 0),
  });
}

log('\n阶段  天数  每天集数  单日时长  单集时长  每集金币');
for (const x of plan) {
  log(
    `  ${x.code.padEnd(5)} ${String(x.dayCount).padStart(3)}   ${String(x.avgPerDay).padStart(3)}      ${String(x.avgDailyMin).padStart(3)}分     ${String(x.perEpisodeMin).padStart(3)}分     ${x.coinPerItem}`,
  );
}

if (!APPLY) {
  log('\n预览模式。执行：node tools/sync-playback-full.mjs --apply');
  process.exit(0);
}

/* ---------------- 写入模板 ---------------- */

let created = 0;
db.exec('BEGIN');
try {
  for (const x of plan) {
    if (!x.levelId) continue;
    const id = `official_${x.code}_all`;

    db.prepare(
      `INSERT INTO plan_templates (id, level_id, name, weekday_type, active, created_at)
       VALUES (?, ?, ?, 'all', 1, ?)
       ON CONFLICT(id) DO UPDATE SET
         level_id = excluded.level_id, name = excluded.name, active = 1`,
    ).run(id, x.levelId, `官方编排 · ${x.code}（${x.dayCount} 天）`, now);

    const items = [
      { suffix: 'v', media: 'video', role: 'core', count: x.avgPerDay, targetMin: x.perEpisodeMin, required: 1, sort: 1 },
      { suffix: 'a', media: 'audio', role: 'core', count: 1, targetMin: 8, required: 1, sort: 2 },
    ];
    for (const it of items) {
      db.prepare(
        `INSERT INTO plan_template_items
           (id, template_id, media_type, role, count, target_min, required, sort)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           count = excluded.count, target_min = excluded.target_min,
           required = excluded.required, sort = excluded.sort`,
      ).run(`${id}_${it.suffix}`, id, it.media, it.role, it.count, it.targetMin, it.required, it.sort);
    }

    // 同时把「单日总时长 / 天数」写回 levels，让家长端看到的时长目标也跟官方一致
    db.prepare('UPDATE levels SET target_video_min = ? WHERE id = ?').run(x.avgDailyMin, x.levelId);
    created++;
  }
  db.exec('COMMIT');
} catch (e) {
  db.exec('ROLLBACK');
  console.error('写入失败：', e.message);
  process.exit(1);
}

log(`\n已建立/更新 ${created} 套编排模板`);

// 官方金币规则汇总，给 gold-rules 用
const coinByPhase = plan.map((x) => `${x.code}:${x.coinPerItem}`).join(' ');
log(`\n官方每集金币：${coinByPhase}`);
log(`  典型累积：P1 阶段 30 天共 ${plan.find((x) => x.code === 'P1')?.totalCoins} 币`);
