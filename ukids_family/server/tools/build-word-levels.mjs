/**
 * 构建 word_levels：记录每个词在哪些阶段出现过。
 *
 * ## 为什么需要
 *
 * 官方词卡里 **422 个词跨多个阶段出现**（bicycle 在 P1 和 P12 都要学）。
 * `words.level_id` 只能存一个值，无论选最早还是最晚都会丢失信息：
 *   - 取最早 → P12 的孩子复习不到 P12 该有的词（本地 P12 只有 19 个，官方 52）
 *   - 取最晚 → P1 的孩子少学 44 个词（本地 P1 只剩 80，官方 124）
 *
 * 所以新增 `word_levels(word_id, level_id)` 多对多表：
 *   - `words.level_id` 保留为「首次出现的阶段」，用于排序与默认展示
 *   - `word_levels` 记录全部阶段，按级别筛选时使用
 *
 * ## 幂等
 *
 * 每次清空重建，结果恒定。
 *
 * 用法：
 *   node tools/build-word-levels.mjs            # 预览
 *   node tools/build-word-levels.mjs --apply    # 写入
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, initializeDatabase } from '../src/db.js';

const APPLY = process.argv.includes('--apply');
initializeDatabase();
const log = (...a) => console.log(...a);

function findRoot() {
  let dir = path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'));
  for (let i = 0; i < 6; i++) {
    if (fs.existsSync(path.join(dir, 'ukids_analysis'))) return dir;
    const p = path.dirname(dir); if (p === dir) break; dir = p;
  }
  return path.resolve(process.cwd(), '../..');
}
const CSV = path.join(findRoot(), 'ukids_analysis', 'out', 'full', '4_word_cards.csv');
if (!fs.existsSync(CSV)) {
  console.error('找不到词卡 CSV:', CSV);
  process.exit(1);
}

function parseCsv(text) {
  const rows = []; let row = []; let f = ''; let q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) { if (c === '"') { if (text[i + 1] === '"') { f += '"'; i++; } else q = false; } else f += c; }
    else if (c === '"') q = true;
    else if (c === ',') { row.push(f); f = ''; }
    else if (c === '\n') { row.push(f); rows.push(row); row = []; f = ''; }
    else if (c !== '\r') f += c;
  }
  if (f || row.length) { row.push(f); rows.push(row); }
  return rows;
}

const raw = parseCsv(fs.readFileSync(CSV, 'utf8'));
const header = raw[0].map((x) => x.replace(/^\uFEFF/, '').trim());
const iPhase = header.indexOf('phase_no');
const iWord = header.indexOf('word');

const levelByCode = new Map(
  db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
);

// word(lower) → Set(phase)
const wordPhases = new Map();
for (const r of raw.slice(1)) {
  if (!r || r.length <= 1) continue;
  const w = (r[iWord] || '').trim().toLowerCase();
  const p = Number(r[iPhase]) || 0;
  if (!w || !p) continue;
  if (!wordPhases.has(w)) wordPhases.set(w, new Set());
  wordPhases.get(w).add(p);
}
log(`词卡 ${wordPhases.size} 个唯一词`);

// 本地官方词
const local = db
  .prepare("SELECT id, text FROM words WHERE status='active' AND id LIKE 'official_%'")
  .all();
const localByText = new Map(local.map((w) => [w.text.toLowerCase(), w]));
log(`本地官方词 ${local.length} 个`);

const pairs = [];
let noMatch = 0;
for (const [text, phases] of wordPhases) {
  const w = localByText.get(text);
  if (!w) { noMatch++; continue; }
  for (const p of phases) {
    const levelId = levelByCode.get(`P${p}`);
    if (levelId) pairs.push([w.id, levelId]);
  }
}
log(`可建立 ${pairs.length} 条词-阶段关系，未匹配 ${noMatch} 个词`);

// 每阶段应有词数
const perPhase = new Map();
for (const [, lv] of pairs) perPhase.set(lv, (perPhase.get(lv) || 0) + 1);
log('\n各阶段（多对多后的真实词数）：');
for (let p = 1; p <= 24; p++) {
  const levelId = levelByCode.get(`P${p}`);
  log(`  P${String(p).padEnd(3)} ${String(perPhase.get(levelId) || 0).padStart(4)}`);
}

if (!APPLY) {
  log('\n预览。执行：node tools/build-word-levels.mjs --apply');
  process.exit(0);
}

db.exec('BEGIN');
try {
  db.prepare('DELETE FROM word_levels').run();
  const ins = db.prepare('INSERT OR IGNORE INTO word_levels (word_id, level_id) VALUES (?, ?)');
  for (const [wid, lv] of pairs) ins.run(wid, lv);
  db.exec('COMMIT');
} catch (e) {
  db.exec('ROLLBACK');
  console.error('写入失败：', e.message);
  process.exit(1);
}

log(`\n已写入 ${pairs.length} 条词-阶段关系。`);

// 校验：按级别查询是否与 CSV 一致
log('\n校验（按级别筛选的词数）：');
let ok = 0;
for (let p = 1; p <= 24; p++) {
  const levelId = levelByCode.get(`P${p}`);
  const n = db
    .prepare(
      `SELECT COUNT(1) AS n FROM words w WHERE w.status='active'
       AND EXISTS (SELECT 1 FROM word_levels wl WHERE wl.word_id = w.id AND wl.level_id = ?)`,
    )
    .get(levelId).n;
  const expect = perPhase.get(levelId) || 0;
  if (n === expect) ok++;
  else log(`  P${p}: 实际 ${n}, 预期 ${expect}`);
}
log(`  ${ok}/24 个阶段与词卡一致`);
