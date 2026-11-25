/**
 * 从阶段词表补齐词库。
 *
 * `3_阶段词表.csv`（3394 行）比 `4_word_cards.csv` 更全：
 * 校验发现本地还缺 440 个词。这个脚本把它们补进来。
 *
 * 差异原因：词卡 CSV 只收录「官方下发过词卡的词」，
 * 阶段词表收录「该阶段内容里出现的所有词」，后者范围更大。
 *
 * 只用文本（单词/中文/剑桥等级），媒体字段一律留空。
 *
 * 用法：
 *   node tools/import-phase-words.mjs            # 预览
 *   node tools/import-phase-words.mjs --apply    # 写入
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

const CSV = path.join(findRoot(), 'ukids_analysis', 'out', 'phase_detail', '3_阶段词表.csv');
if (!fs.existsSync(CSV)) {
  console.error('找不到阶段词表:', CSV);
  process.exit(1);
}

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
        } else inQuotes = false;
      } else field += ch;
    } else if (ch === '"') inQuotes = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n') {
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else if (ch !== '\r') field += ch;
  }
  if (field || row.length) {
    row.push(field);
    rows.push(row);
  }
  return rows;
}

const raw = parseCsv(fs.readFileSync(CSV, 'utf8'));
const header = raw[0].map((h) => h.replace(/^\uFEFF/, '').trim());
const iPhase = header.indexOf('阶段');
const iWord = header.indexOf('单词');
const iCn = header.indexOf('中文');
const iCamb = header.indexOf('剑桥等级');

if ([iPhase, iWord, iCn].some((i) => i < 0)) {
  console.error('CSV 缺少必需列，表头：', header.join(','));
  process.exit(1);
}

const family = db.prepare('SELECT id FROM families LIMIT 1').get();
const levelByCode = new Map(
  db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
);

const existing = new Set(
  db.prepare("SELECT LOWER(text) AS t FROM words WHERE status='active'").all().map((r) => r.t),
);

// 按词去重，取最早阶段
const toAdd = new Map();
for (const r of raw.slice(1)) {
  if (!r || r.length <= 1) continue;
  const word = (r[iWord] || '').trim();
  if (!word) continue;
  const key = word.toLowerCase();
  if (existing.has(key)) continue;

  const phase = Number((r[iPhase] || '').replace(/^P/i, '')) || 0;
  const entry = {
    word,
    cn: (r[iCn] || '').trim(),
    camb: iCamb >= 0 ? (r[iCamb] || '').trim() : '',
    phase,
  };
  const prev = toAdd.get(key);
  if (!prev || (phase > 0 && phase < prev.phase)) toAdd.set(key, entry);
}

log(`阶段词表读入 ${raw.length - 1} 行`);
log(`本地缺 ${toAdd.size} 个词\n`);

if (toAdd.size === 0) {
  log('没有需要补充的词。');
  process.exit(0);
}

const stmt = db.prepare(
  `INSERT INTO words
     (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
      image_url, audio_url, level_id, content_id, episode_id, at_sec,
      category, status, created_at, updated_at)
   VALUES (?, ?, ?, ?, '', ?, '', '', '', '', ?, NULL, NULL, 0, ?, 'active', ?, ?)
   ON CONFLICT(id) DO UPDATE SET
     meaning = excluded.meaning, level_id = excluded.level_id, updated_at = excluded.updated_at`,
);

let added = 0;
const byPhase = new Map();

db.exec('BEGIN');
try {
  for (const e of toAdd.values()) {
    const levelId = levelByCode.get(`P${e.phase || 1}`) ?? 1;
    // 用词本身生成稳定 id，避免与 official_ 词卡冲突
    const slug = e.word.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
    const id = `phasew_${slug}`;
    if (APPLY) {
      stmt.run(id, family.id, 'word', e.word, e.cn, levelId, e.camb || '官方词表', now, now);
    }
    added++;
    byPhase.set(e.phase, (byPhase.get(e.phase) || 0) + 1);
  }
  db.exec(APPLY ? 'COMMIT' : 'ROLLBACK');
} catch (err) {
  db.exec('ROLLBACK');
  console.error('导入失败：', err.message);
  process.exit(1);
}

log(APPLY ? '=== 已补充 ===' : '=== 预览（加 --apply 才写入） ===');
log(`  计划写入 ${added} 个词`);
for (const [p, n] of [...byPhase].sort((a, b) => a[0] - b[0])) {
  if (n > 0) log(`    P${String(p).padStart(2)}  ${n}`);
}

const total = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n;
log(`\n  当前在架词 ${total}`);
