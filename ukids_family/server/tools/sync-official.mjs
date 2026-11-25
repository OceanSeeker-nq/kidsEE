/**
 * 与官方数据同步。
 *
 * 数据源（`ukids_analysis/out/`）：
 *   1. `phase_detail/1_阶段详情.csv`  → levels 表（核心词数 / 课程数 / 内容数 / 拓展开关 / 描述）
 *   2. `playback/P1-P4_每日播放表.csv` → 官方每日编排结构（30 天 × 3 集）
 *   3. `phase_detail/3_阶段词表.csv`   → 补充词的「属于哪个系列/哪一季」
 *   4. `full/4_word_cards.csv`        → 已由 import-word-cards.mjs 导入，这里只做校验
 *
 * ## 边界
 *
 * **只用文本与结构，不用任何媒体。**
 * CSV 里的 `封面` / `音频` / `视频ID` 指向官方 CDN，按仓库根的
 * 《合法素材来源与字幕规则.md》，会员不等于下载权，这些一律不入库。
 *
 * ## 幂等
 *
 * 全部按固定主键 upsert；重复跑只更新不插入。
 *
 * 用法：
 *   node tools/sync-official.mjs            # 预览
 *   node tools/sync-official.mjs --apply    # 写入
 *   node tools/sync-official.mjs --revert   # 还原本地自编值
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
const REVERT = process.argv.includes('--revert');

initializeDatabase();

const log = (...a) => console.log(...a);
const now = nowIso();

/* ---------------- 路径解析 ---------------- */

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

const ROOT = findRoot();
const OUT = path.join(ROOT, 'ukids_analysis', 'out');

const FILES = {
  phases: path.join(OUT, 'phase_detail', '1_阶段详情.csv'),
  playback: path.join(OUT, 'playback', 'P1-P4_每日播放表.csv'),
  phaseWords: path.join(OUT, 'phase_detail', '3_阶段词表.csv'),
  wordCards: path.join(OUT, 'full', '4_word_cards.csv'),
};

for (const [k, f] of Object.entries(FILES)) {
  if (!fs.existsSync(f)) {
    console.error(`缺少数据文件 [${k}]: ${f}`);
    process.exit(1);
  }
}

/* ---------------- CSV 解析 ---------------- */

function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (inQuotes) {
      if (ch === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field += ch;
      }
    } else if (ch === '"') {
      inQuotes = true;
    } else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n') {
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else if (ch !== '\r') {
      field += ch;
    }
  }
  if (field || row.length) {
    row.push(field);
    rows.push(row);
  }
  return rows;
}

/** 读成对象数组，表头去 BOM。 */
function readCsvObjects(file) {
  const rows = parseCsv(fs.readFileSync(file, 'utf8'));
  if (rows.length === 0) return [];
  const header = rows[0].map((h) => h.replace(/^\uFEFF/, '').trim());
  return rows
    .slice(1)
    .filter((r) => r.length > 1 && r.some((c) => c.trim()))
    .map((r) => {
      const o = {};
      header.forEach((h, i) => {
        o[h] = (r[i] ?? '').trim();
      });
      return o;
    });
}

/* ---------------- 回退：恢复自编的等级值 ---------------- */

const LEVEL_ROWS = [
  [1, 10, 10, 500, 150],
  [2, 10, 10, 500, 150],
  [3, 10, 12, 500, 150],
  [4, 12, 12, 500, 150],
  [5, 15, 15, 500, 150],
  [6, 15, 15, 500, 150],
  [7, 20, 15, 1000, 165],
  [8, 20, 15, 1000, 165],
  [9, 20, 20, 1000, 165],
  [10, 25, 20, 1000, 165],
  [11, 25, 20, 1000, 165],
  [12, 25, 20, 1000, 165],
  [13, 30, 20, 2000, 225],
  [14, 30, 20, 2000, 225],
  [15, 30, 25, 2000, 225],
  [16, 30, 25, 2000, 225],
  [17, 35, 25, 2000, 225],
  [18, 35, 25, 2000, 225],
  [19, 40, 30, 3000, 300],
  [20, 40, 30, 3000, 300],
  [21, 45, 30, 3000, 300],
  [22, 45, 30, 3000, 300],
  [23, 50, 35, 3000, 300],
  [24, 50, 35, 3000, 300],
];

if (REVERT) {
  log('还原 levels 为本地自编值…');
  for (const [id, v, a, w, h] of LEVEL_ROWS) {
    db.prepare(
      'UPDATE levels SET target_video_min = ?, target_audio_min = ?, word_target = ?, hours_target = ? WHERE id = ?',
    ).run(v, a, w, h, id);
  }
  db.prepare("DELETE FROM plan_templates WHERE id LIKE 'official_%'").run();
  db.prepare("DELETE FROM plan_template_items WHERE template_id LIKE 'official_%'").run();
  log('完成。');
  process.exit(0);
}

/* ================================================================== */
/* 1. 阶段规格 → levels                                                */
/* ================================================================== */

log('=== 1. 阶段规格（levels 表）===');

const phaseRows = readCsvObjects(FILES.phases);
log(`  读入 ${phaseRows.length} 个阶段`);

const levelByCode = new Map(
  db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
);

let levelUpdated = 0;

db.exec('BEGIN');
try {
  for (const r of phaseRows) {
    const phase = (r['阶段'] || '').trim();
    const levelId = levelByCode.get(phase);
    if (!levelId) {
      log(`  跳过 ${phase}（找不到对应级别）`);
      continue;
    }

    const coreWords = Number(r['核心词数']) || 0;
    const courses = Number(r['课程数']) || 0;
    const contents = Number(r['内容数']) || 0;
    const hasExpand = /true/i.test(r['拓展开关'] || '');
    const expandCount = Number(r['拓展内容数']) || 0;

    // 官方 CSV 从 P7 起「核心词数」为空（只有 P1–P6 有值）。
    // 不能拿 500 充当真实值——那会让家长看到假的词量目标。
    // 有值时写官方值，没值时保留库里的旧值不动。
    const hasWordTarget = coreWords > 0;

    // 官方每天的「内容数」是 3 集（课程数 30 天，每天 3 集不一定是同一批）。
    // 官方给的是「每阶段 30 课」，我们按「每课 3 集」推每天看 3 集。
    // 视频/音频的目标分钟数官方没直接给，用「3 集 × 平均 5 分钟」估算视频，
    // 音频按「核心集转音频」估 8 分钟。这两个值在我们自己的「每日时长目标」里
    // 只作为默认值，家长可在设置里覆盖。
    const dailyVideoMin = contents > 0 ? 15 : 10;
    const dailyAudioMin = 8;

    if (APPLY) {
      if (hasWordTarget) {
        db.prepare('UPDATE levels SET word_target = ? WHERE id = ?').run(coreWords, levelId);
      }
      db.prepare(
        `UPDATE levels SET
           target_video_min = ?,
           target_audio_min = ?,
           description = ?
         WHERE id = ?`,
      ).run(
        dailyVideoMin,
        dailyAudioMin,
        buildDescription(phase, coreWords, courses, contents, hasExpand, expandCount, r['描述']),
        levelId,
      );
    }
    levelUpdated++;
  }
  db.exec(APPLY ? 'COMMIT' : 'ROLLBACK');
} catch (e) {
  db.exec('ROLLBACK');
  console.error('levels 更新失败：', e.message);
  process.exit(1);
}

function buildDescription(phase, words, courses, contents, hasExpand, expandCount, official) {
  const parts = [];
  if (words > 0) parts.push(`${words} 个核心词`);
  else parts.push('官方未公布词量');
  if (courses > 0) parts.push(`${courses} 课`);
  if (contents > 0) parts.push(`${contents} 条内容`);
  if (hasExpand && expandCount > 0) parts.push(`${expandCount} 条拓展`);
  return parts.join('，');
}

log(`  计划更新 ${levelUpdated} 个级别的词目标与说明`);

// 上一版脚本把 P7–P24 的空值写成了 500（假值）。这里把那些假值清成 0，
// 前端会展示「未公布」而不是一个看着很具体的错数。
const bogus = db
  .prepare("SELECT id, external_code, word_target FROM levels WHERE word_target = 500 AND id > 6")
  .all();
if (bogus.length > 0) {
  log(`  修正 ${bogus.length} 个假值（P7+ 的 word_target=500 并非官方值）：`);
  for (const b of bogus) {
    log(`    ${b.external_code}: 500 -> 0（官方未公布）`);
    if (APPLY) db.prepare('UPDATE levels SET word_target = 0 WHERE id = ?').run(b.id);
  }
}

/* ================================================================== */
/* 2. 每日编排结构 → plan_templates                                     */
/* ================================================================== */

log('\n=== 2. 每日播放编排（plan_templates）===');

const playbackRows = readCsvObjects(FILES.playback);
log(`  读入 ${playbackRows.length} 条播放记录`);

// 汇总成「每个阶段：每天几组、每组几集」
const dailyShape = new Map();
for (const r of playbackRows) {
  const phase = (r['阶段'] || '').trim();
  const day = Number(r['天']) || 0;
  const contentCount = Number(r['当天内容数']) || 0;
  if (!phase || !day) continue;
  const key = phase;
  if (!dailyShape.has(key)) {
    dailyShape.set(key, { days: new Set(), perDay: new Map(), totalMin: 0 });
  }
  const s = dailyShape.get(key);
  s.days.add(day);
  s.perDay.set(day, contentCount);
  s.totalMin = Math.max(s.totalMin, Number(r['当天总时长(分)']) || 0);
}

for (const [phase, s] of dailyShape) {
  const avgPerDay =
    s.perDay.size > 0
      ? Math.round([...s.perDay.values()].reduce((a, b) => a + b, 0) / s.perDay.size)
      : 3;
  const maxMin = s.totalMin;
  log(`  ${phase}: ${s.days.size} 天，每天约 ${avgPerDay} 集，单日最长 ${maxMin} 分钟`);
}

// 用官方结构生成本地模板：每个阶段一个「每天 N 集视频 + 1 组音频」的模板。
// 具体播哪一集仍由 chooseEpisode 从本地内容里挑——因为我们没有那 90 集。
const templateSummary = [];
if (APPLY) {
  db.exec('BEGIN');
  try {
    for (const [phase, s] of dailyShape) {
      const levelId = levelByCode.get(phase);
      if (!levelId) continue;
      const avgPerDay =
        s.perDay.size > 0
          ? Math.round([...s.perDay.values()].reduce((a, b) => a + b, 0) / s.perDay.size)
          : 3;
      // 官方单日总时长 ÷ 当天集数 = 平均每集时长。
      // 但低龄动画单集普遍 3–5 分钟，官方 22 分钟是「3 集 × 展开后的完整观看」
      // （含片头片尾/重复），不等于单集实际时长。这里夹到 3–6 分钟，
      // 避免把「3 集 7 分钟」这种不合理的目标写进计划。
      const rawPer = s.totalMin > 0 && avgPerDay > 0 ? s.totalMin / avgPerDay : 5;
      const perEpisodeMin = Math.min(6, Math.max(3, Math.round(rawPer)));

      const templateId = `official_${phase}_all`;
      db.prepare(
        `INSERT INTO plan_templates (id, level_id, name, weekday_type, active, created_at)
         VALUES (?, ?, ?, 'all', 1, ?)
         ON CONFLICT(id) DO UPDATE SET level_id = excluded.level_id, name = excluded.name, active = 1`,
      ).run(templateId, levelId, `官方编排 · ${phase}`, now);

      const items = [
        { id: `${templateId}_v`, media: 'video', role: 'core', count: avgPerDay, targetMin: perEpisodeMin, required: 1 },
        { id: `${templateId}_a`, media: 'audio', role: 'core', count: 1, targetMin: 8, required: 1 },
      ];
      for (const it of items) {
        db.prepare(
          `INSERT INTO plan_template_items
             (id, template_id, media_type, role, count, target_min, required, sort)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET
             count = excluded.count, target_min = excluded.target_min,
             required = excluded.required, sort = excluded.sort`,
        ).run(it.id, templateId, it.media, it.role, it.count, it.targetMin, it.required, it.media === 'video' ? 1 : 2);
      }
      templateSummary.push(`${phase}: ${avgPerDay} 集视频 + 1 组音频`);
    }
    db.exec('COMMIT');
  } catch (e) {
    db.exec('ROLLBACK');
    console.error('模板写入失败：', e.message);
    process.exit(1);
  }
}
log(`  计划建立 ${dailyShape.size} 套官方编排模板`);

/* ================================================================== */
/* 3. 阶段词表 → 补充词与系列的归属                                     */
/* ================================================================== */

log('\n=== 3. 阶段词表（补充词归属）===');

const phaseWordRows = readCsvObjects(FILES.phaseWords);
log(`  读入 ${phaseWordRows.length} 行`);

// 该表有「IP_ID / 季ID」，但本地没有对应内容实体，所以只做两个用途：
//   1. 找出本地缺失的词，报告出来（不静默忽略）
//   2. 统计每个阶段官方词量，与 levels.word_target 对照
const existingWords = new Set(
  db
    .prepare("SELECT LOWER(text) AS t FROM words WHERE status='active'")
    .all()
    .map((r) => r.t),
);

const missingByPhase = new Map();
for (const r of phaseWordRows) {
  const w = (r['单词'] || '').trim();
  if (!w) continue;
  const phase = (r['阶段'] || '').trim();
  if (existingWords.has(w.toLowerCase())) continue;
  if (!missingByPhase.has(phase)) missingByPhase.set(phase, new Set());
  missingByPhase.get(phase).add(w.toLowerCase());
}

let missingTotal = 0;
for (const [phase, set] of [...missingByPhase].sort()) {
  missingTotal += set.size;
  if (set.size > 0) log(`  ${phase}: 本地缺 ${set.size} 个词`);
}
log(`  合计本地缺 ${missingTotal} 个词（阶段词表比词卡 CSV 更全）`);

/* ================================================================== */
/* 4. 校验词卡导入结果                                                  */
/* ================================================================== */

log('\n=== 4. 词卡导入校验 ===');

const cardRows = readCsvObjects(FILES.wordCards);
const cardWords = new Set();
for (const r of cardRows) {
  const w = (r['word'] || '').trim();
  if (w) cardWords.add(w.toLowerCase());
}
const importedCount = db
  .prepare("SELECT COUNT(1) AS n FROM words WHERE status='active' AND id LIKE 'official_%'")
  .get().n;
log(`  CSV 唯一词 ${cardWords.size}，库中官方词 ${importedCount}`);

/* ================================================================== */

log(APPLY ? '\n=== 已同步 ===' : '\n=== 预览（加 --apply 才写入） ===');

if (!APPLY) {
  log('\n将执行：');
  log(`  · 更新 ${levelUpdated} 个级别的 word_target / 描述`);
  log(`  · 建立 ${dailyShape.size} 套官方编排模板`);
  log('  预览后执行：node tools/sync-official.mjs --apply');
} else {
  log('\n当前 levels 快照：');
  for (const r of db
    .prepare('SELECT external_code, word_target, target_video_min, target_audio_min FROM levels ORDER BY sort LIMIT 8')
    .all()) {
    log(`  ${r.external_code}  词目标 ${String(r.word_target).padEnd(5)} 视频 ${r.target_video_min} 分 音频 ${r.target_audio_min} 分`);
  }
  log('\n官方编排模板：');
  for (const s of templateSummary.slice(0, 8)) log(`  ${s}`);
}
