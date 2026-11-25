/**
 * 从官方抓取的词卡 CSV 导入本地词库。
 *
 * 数据源：`ukids_analysis/out/full/4_word_cards.csv`（6053 行 → 1360 唯一词）
 *
 * ## 只用文本，不用媒体
 *
 * CSV 里的 `cover_url` / `mp3_url` 指向 `static.ukids.cn` / `audio.ukids.cn`，
 * 那是官方 CDN 的真实资源。按 [合法素材来源与字幕规则.md] 的结论：
 *   会员 ≠ 下载权，官方 App 的音视频/封面/字幕都不可外链或下载。
 * 所以本脚本**只导入语言知识本身**（单词、中文释义、剑桥等级、所属阶段），
 * 媒体字段一律留空，交给系统 TTS 发音 + emoji 配图兜底。
 *
 * ## 字段映射
 *
 *   word        → words.text
 *   word_cn     → words.meaning
 *   type 1/2    → kind = 'word' / 'sentence'
 *   phase_no    → level_id（P1–P24 正好等于 levels 表 1–24）
 *   cambridge_level → category（"剑少1级" 等，保留原始标签）
 *   times       → at_sec（开始时间，秒。用于点读时间轴）
 *   word_lib_id → id（官方稳定 ID，幂等 upsert 的锚点）
 *
 * ## 幂等
 *
 * 用 `official_<word_lib_id>` 作主键，重复跑只更新不重复插入。
 * 已有的 22 个演示词（`word_*` 前缀）不受影响。
 *
 * 用法：
 *   node tools/import-word-cards.mjs            # 预览
 *   node tools/import-word-cards.mjs --apply    # 导入
 *   node tools/import-word-cards.mjs --revert   # 删掉导入的词
 */
import fs from 'node:fs';
import path from 'node:path';
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
const REVERT = process.argv.includes('--revert');

initializeDatabase();

/** 从脚本位置向上找仓库根（含 ukids_analysis 的那一层），不依赖 cwd。 */
function resolveCsvPath() {
  const rel = 'ukids_analysis/out/full/4_word_cards.csv';
  let dir = path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'));
  for (let i = 0; i < 6; i++) {
    const candidate = path.join(dir, rel);
    if (fs.existsSync(candidate)) return candidate;
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  // 最后的猜测：仓库根下
  return path.resolve(process.cwd(), '../../', rel);
}

const CSV_PATH = resolveCsvPath();

const log = (...a) => console.log(...a);

if (!fs.existsSync(CSV_PATH)) {
  console.error(`找不到 CSV：${CSV_PATH}`);
  process.exit(1);
}

const family = db.prepare('SELECT id FROM families LIMIT 1').get();
if (!family) {
  console.error('数据库里还没有家庭，先启动一次服务完成初始化。');
  process.exit(1);
}
const familyId = family.id;

/* ---------------- CSV 解析（字段里有逗号和引号，不能用 split） ---------------- */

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

/** `00:01:40,980` → 100（秒，取下整） */
function parseStartSec(times) {
  const m = String(times || '').match(/^(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})/);
  if (!m) return 0;
  return Number(m[1]) * 3600 + Number(m[2]) * 60 + Number(m[3]);
}

/* ---------------- 读 CSV 并按词去重 ---------------- */

const raw = fs.readFileSync(CSV_PATH, 'utf8');
const rows = parseCsv(raw);
const header = rows[0].map((h) => h.replace(/^\uFEFF/, '').trim());
const col = (name) => header.indexOf(name);

const I = {
  phase: col('phase_no'),
  word: col('word'),
  cn: col('word_cn'),
  type: col('type'),
  camb: col('cambridge_level'),
  times: col('times'),
  libId: col('word_lib_id'),
};

for (const [k, v] of Object.entries(I)) {
  if (v < 0) {
    console.error(`CSV 缺少列 ${k}，表头：${header.join(',')}`);
    process.exit(1);
  }
}

/** word(lower) → 汇总后的词条。同一个词可能在多个阶段重复出现，取最早阶段。 */
const byWord = new Map();

for (const r of rows.slice(1)) {
  if (!r || r.length <= 1) continue;
  const text = (r[I.word] || '').trim();
  if (!text) continue;

  const key = text.toLowerCase();
  const phase = Number(r[I.phase]) || 1;
  const entry = {
    libId: (r[I.libId] || '').trim(),
    text,
    meaning: (r[I.cn] || '').trim(),
    type: (r[I.type] || '1').trim(),
    camb: (r[I.camb] || '').trim(),
    atSec: parseStartSec(r[I.times]),
    phase,
  };

  const existing = byWord.get(key);
  if (!existing) {
    byWord.set(key, entry);
  } else {
    // 同一个词跨阶段出现：保留最早的阶段（孩子先学），但补齐空字段
    if (phase < existing.phase) existing.phase = phase;
    if (!existing.meaning && entry.meaning) existing.meaning = entry.meaning;
    if (!existing.camb && entry.camb) existing.camb = entry.camb;
    if (!existing.atSec && entry.atSec) existing.atSec = entry.atSec;
  }
}

log(`CSV 解析出 ${byWord.size} 个唯一词`);

/* ---------------- 等级映射 ---------------- */

const levelRows = db.prepare('SELECT id, external_code FROM levels').all();
const levelByCode = new Map(levelRows.map((l) => [l.external_code, l.id]));

function levelIdForPhase(phase) {
  const code = `P${phase}`;
  return levelByCode.get(code) ?? null;
}

/* ---------------- 撤销 ---------------- */

if (REVERT) {
  const r = db.prepare("DELETE FROM words WHERE id LIKE 'official_%'").run();
  // 连带删掉这些词的学习进度，避免孤儿记录
  db.prepare("DELETE FROM word_progress WHERE word_id NOT IN (SELECT id FROM words)").run();
  db.prepare("DELETE FROM word_favorites WHERE word_id NOT IN (SELECT id FROM words)").run();
  log(`已删除 ${r.changes} 个导入词。`);
  process.exit(0);
}

/* ---------------- 主流程 ---------------- */

const now = nowIso();

const insertStmt = db.prepare(
  `INSERT INTO words
     (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
      image_url, audio_url, level_id, content_id, episode_id, at_sec,
      category, status, created_at, updated_at)
   VALUES (?, ?, ?, ?, '', ?, '', '', '', '', ?, NULL, NULL, ?, ?, 'active', ?, ?)
   ON CONFLICT(id) DO UPDATE SET
     text = excluded.text,
     meaning = excluded.meaning,
     level_id = excluded.level_id,
     at_sec = excluded.at_sec,
     category = excluded.category,
     kind = excluded.kind,
     updated_at = excluded.updated_at`,
);

let inserted = 0;
let skipped = 0;
const byLevel = new Map();
const kindCount = { word: 0, sentence: 0 };

db.exec('BEGIN');
try {
  for (const e of byWord.values()) {
    const levelId = levelIdForPhase(e.phase);
    if (levelId == null) {
      skipped++;
      continue;
    }
    // 官方没有 word_lib_id 时用词本身做稳定 id
    const stableKey = e.libId || e.text.toLowerCase().replace(/[^a-z0-9]+/g, '-');
    const id = `official_${stableKey}`;
    const kind = e.type === '2' ? 'sentence' : 'word';

    if (APPLY) {
      insertStmt.run(
        id,
        familyId,
        kind,
        e.text,
        e.meaning,
        levelId,
        e.atSec,
        e.camb || '官方词表',
        now,
        now,
      );
    }
    inserted++;
    kindCount[kind]++;
    byLevel.set(e.phase, (byLevel.get(e.phase) || 0) + 1);
  }
  db.exec(APPLY ? 'COMMIT' : 'ROLLBACK');
} catch (error) {
  db.exec('ROLLBACK');
  console.error('导入失败，已回滚：', error.message);
  process.exit(1);
}

log(APPLY ? '\n=== 已导入 ===' : '\n=== 预览（加 --apply 才写入） ===');
log(`  计划写入 ${inserted} 个词（单词 ${kindCount.word} / 句子 ${kindCount.sentence}）`);
log(`  跳过 ${skipped} 个（找不到对应级别）`);
log('\n  各阶段词数：');
for (let p = 1; p <= 24; p++) {
  const n = byLevel.get(p) || 0;
  if (n > 0) log(`    P${String(p).padStart(2)}  ${n}`);
}

log('\n=== 当前 words 表 ===');
const total = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n;
const official = db.prepare("SELECT COUNT(1) AS n FROM words WHERE id LIKE 'official_%'").get().n;
const demo = db
  .prepare("SELECT COUNT(1) AS n FROM words WHERE status='active' AND id NOT LIKE 'official_%'")
  .get().n;
log(`  合计 ${total}（官方导入 ${official} + 原有演示 ${demo}）`);

if (!APPLY) {
  log('\n确认后执行：node tools/import-word-cards.mjs --apply');
}
