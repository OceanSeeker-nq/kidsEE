/**
 * 从本地资源服务（http://127.0.0.1:8000）导入 P1–P4 真实内容。
 *
 * ## 关键：路径必须从服务器实际 href 拿，不能自己拼
 *
 * 实测发现两个陷阱：
 *   1. 目录名里的括号是**全角 `（`**，而 CSV 里写的是半角 `(`。
 *      自己拼路径一定 404。
 *   2. 服务器返回的 href 是「未编码的中文 + 绝对路径」，
 *      必须原样返回给服务器（只把空格转 %20），不能 encodeURIComponent 整段。
 *
 * 所以流程是：从 `/` 开始逐级跟随 href，把**服务器返回的真实名字**
 * 建成索引，再用它拼 URL。这样与服务端 100% 一致。
 *
 * ## 数据源（唯一事实来源）
 *   `06_清单/内容清单.csv`   110 条
 *   `06_清单/排课表.csv`     330 条
 *   `06_清单/词表.csv`       459 条
 *
 * 用法：
 *   node tools/import-resource-service.mjs              # 预览
 *   node tools/import-resource-service.mjs --apply      # 写入
 *   node tools/import-resource-service.mjs --revert     # 撤销
 */
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
const REVERT = process.argv.includes('--revert');
const BASE = process.env.RES_BASE || 'http://127.0.0.1:8000';

initializeDatabase();
const log = (...a) => console.log(...a);
const now = nowIso();

/* ---------------- 与服务端对话 ---------------- */

/** 把「未编码的原始路径」变成一个服务器认的 URL：只转空格，中文原样 */
const toUrl = (rawPath) => `${BASE}${encodeURIComponent(rawPath).replace(/%2F/g, '/').replace(/%20/g, '%20')}`;
/** 更简单可靠：只把空格和 # 这类会截断 URL 的字符转掉，中文/括号/全角一律原样 */
const toUrl2 = (rawPath) => BASE + rawPath.replace(/#/g, '%23').replace(/ /g, '%20');

async function fetchText(url) {
  const res = await fetch(url, { signal: AbortSignal.timeout(30000) });
  return { status: res.status, text: await res.text() };
}

function hrefs(html) {
  return [...html.matchAll(/href="([^"]*)"/g)]
    .map((m) => m[1])
    .filter((h) => h && h !== '/' && !h.includes('..'));
}

/** 递归爬：rawPath 必须是服务器真实名字组成的路径 */
async function crawl(rawPath, acc, depth = 0) {
  if (depth > 3) return;
  const r = await fetchText(toUrl2(rawPath + '/'));
  if (r.status !== 200) return;
  for (const href of hrefs(r.text)) {
    // 服务器给的是绝对路径（含中文），直接当作下一个 rawPath
    const childRaw = href.startsWith('/') ? href : rawPath + '/' + href;
    if (childRaw === rawPath || childRaw === rawPath + '/') continue;

    const isFile = /\.[a-z0-9]{2,5}$/i.test(childRaw);
    if (isFile) {
      const dir = childRaw.slice(0, childRaw.lastIndexOf('/'));
      const name = childRaw.slice(childRaw.lastIndexOf('/') + 1).replace(/\.[a-z0-9]+$/i, '');
      const ext = (childRaw.match(/\.([a-z0-9]+)$/i) || [, ''])[1].toLowerCase();
      if (!acc[dir]) acc[dir] = { files: [], byName: new Map() };
      acc[dir].files.push({ name, ext, rawPath: childRaw });
      acc[dir].byName.set(name, { name, ext, rawPath: childRaw });
    } else {
      await crawl(childRaw, acc, depth + 1);
    }
  }
}

/* ---------------- CSV ---------------- */

let MANIFEST_DIR = null;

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

async function fetchCsv(name) {
  const raw = `/06_清单/${name}`;
  // 清单目录名也可能带全角字符，用爬到的真实路径
  const real = MANIFEST_DIR ? `${MANIFEST_DIR}/${name}` : raw;
  const r = await fetchText(toUrl2(real));
  if (r.status !== 200) throw new Error(`${name} 取不到：HTTP ${r.status}`);
  const rows = parseCsv(r.text);
  const header = rows[0].map((h) => h.replace(/^\uFEFF/, '').trim());
  return rows.slice(1)
    .filter((x) => x.length > 1 && x.some((c) => c.trim()))
    .map((x) => { const o = {}; header.forEach((h, i) => (o[h] = (x[i] ?? '').trim())); return o; });
}
/* ---------------- 撤销 ---------------- */

if (REVERT) {
  db.prepare("DELETE FROM episode_subtitles WHERE id LIKE 'res_%'").run();
  db.prepare("DELETE FROM episode_media WHERE id LIKE 'res_%'").run();
  db.prepare("DELETE FROM words WHERE id LIKE 'res_word_%'").run();
  db.prepare("DELETE FROM episodes WHERE id LIKE 'res_%'").run();
  db.prepare("DELETE FROM contents WHERE id LIKE 'res_%'").run();
  db.prepare('DELETE FROM official_schedule').run();
  log('已撤销资源服务导入的数据。');
  process.exit(0);
}

/* ================================================================== */
/* 1. 爬全站，建真实文件索引                                            */
/* ================================================================== */

log(`资源服务: ${BASE}`);
log('爬取目录结构（用服务器返回的真实路径）…');

const FILM_DIRS = [
  '/01_视频/Super Simple Songs',
  '/01_视频/开口说英语',
];
// 先从根拿真实目录名，避免全角/半角差异
const rootRes = await fetchText(toUrl2('/'));
const rootNames = hrefs(rootRes.text);
const findRoot = (kw) => rootNames.find((h) => h.includes(kw)) || null;

const videoRoot = findRoot('视频');
const subtitleRoot = findRoot('字幕');
const coverRoot = findRoot('封面');
const imgRoot = findRoot('词卡图片');
const audRoot = findRoot('词卡音频');
const MANIFEST_DIR_RES = findRoot('清单');
MANIFEST_DIR = MANIFEST_DIR_RES;

log(`  视频目录: ${videoRoot}`);
log(`  字幕目录: ${subtitleRoot}`);
log(`  封面目录: ${coverRoot}`);
log(`  词卡图:   ${imgRoot}`);
log(`  词卡音:   ${audRoot}`);
log(`  清单:     ${MANIFEST_DIR}`);

const index = {};
await crawl(videoRoot, index);
await crawl(subtitleRoot, index);
await crawl(coverRoot, index);
await crawl(imgRoot, index);
await crawl(audRoot, index);

const dirStats = Object.entries(index).map(([d, v]) => [d, v.files.length]).filter(([, n]) => n > 0);
log('\n文件索引：');
for (const [d, n] of dirStats) log(`  ${decodeURIComponent(d)}: ${n}`);

/** 在某个目录下找文件（按基名，忽略扩展名） */
function findIn(dirRaw, name) {
  const entry = index[dirRaw];
  if (!entry) return null;
  const cands = [
    name,
    name.replace(/[?？]/g, '_'),
    name.replace(/[.。!！?？,，]+$/, ''),
    name.replace(/[?？]/g, '_').replace(/[.!！。]+$/, ''),
  ];
  for (const c of cands) {
    const hit = entry.byName.get(c);
    if (hit) return hit;
  }
  return null;
}

/* ================================================================== */
/* 2. 读清单                                                           */
/* ================================================================== */

const contentRows = await fetchCsv('内容清单.csv');
const scheduleRows = await fetchCsv('排课表.csv');
const wordRows = await fetchCsv('词表.csv');
log(`\n清单：内容 ${contentRows.length} / 排课 ${scheduleRows.length} / 词 ${wordRows.length}`);

const family = db.prepare('SELECT id FROM families LIMIT 1').get();
const levelByCode = new Map(
  db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
);

/* ================================================================== */
/* 3. 匹配季目录                                                       */
/* ================================================================== */

/** 从实际索引里找某个系列+季的目录 */
function findSeasonDir(root, series, season) {
  const want = `${series}/${season}`;
  for (const key of Object.keys(index)) {
    const dec = decodeURIComponent(key);
    if (dec.endsWith(want) || dec.includes(`${series}/`) && dec.includes(season.replace(/[（(]/g, '').slice(0, 2))) {
      return key;
    }
  }
  // 退化：按系列找
  for (const key of Object.keys(index)) {
    const dec = decodeURIComponent(key);
    if (dec.includes(`/${series}/`) && dec.split('/').length >= 4) {
      if (dec.endsWith(season)) return key;
    }
  }
  return null;
}

const seriesMap = new Map();
for (const r of contentRows) {
  const key = `${r['系列']}|${r['季']}`;
  if (!seriesMap.has(key)) seriesMap.set(key, { series: r['系列'], season: r['季'], rows: [] });
  seriesMap.get(key).rows.push(r);
}

log('\n=== 季目录匹配 ===');
const seasonDirs = new Map();
for (const [key, v] of seriesMap) {
  const vDir = findSeasonDir(videoRoot, v.series, v.season);
  const sDir = findSeasonDir(subtitleRoot, v.series, v.season);
  const cDir = findSeasonDir(coverRoot, v.series, v.season);
  seasonDirs.set(key, { v: vDir, s: sDir, c: cDir });
  const vn = vDir ? index[vDir].files.length : 0;
  log(`  ${key}`);
  log(`    视频 ${vn} 个  字幕 ${sDir ? index[sDir].files.length : 0}  封面 ${cDir ? index[cDir].files.length : 0}`);
}

/* ================================================================== */
/* 4. 预览 / 写入                                                      */
/* ================================================================== */

let playable = 0, unplayable = 0;
const unplayList = [];
for (const [key, v] of seriesMap) {
  const d = seasonDirs.get(key);
  for (const r of v.rows) {
    if (d.v && findIn(d.v, r['集名'])) playable++;
    else { unplayable++; unplayList.push(`${key}/${r['集名']}`); }
  }
}
log(`\n可播放 ${playable} / ${contentRows.length}${unplayable ? `，无视频 ${unplayable}` : ''}`);
if (unplayList.length) unplayList.slice(0, 10).forEach((x) => log(`  ✗ ${x}`));

if (!APPLY) {
  log('\n预览模式。执行：node tools/import-resource-service.mjs --apply');
  process.exit(0);
}

let nContent = 0, nEpisode = 0, nSub = 0, nMedia = 0, nWord = 0, nSched = 0;

db.exec('BEGIN');
try {
  const CN_NUM = { 一: 1, 二: 2, 三: 3, 四: 4, 五: 5 };

  for (const [key, v] of seriesMap) {
    const d = seasonDirs.get(key);
    const seasonNo = (() => {
      const m = v.season.match(/(\d+)/);
      if (m) return m[1];
      const cm = v.season.match(/([一二三四五])/);
      return cm ? String(CN_NUM[cm[1]] || 1) : '1';
    })();
    const seriesSlug = v.series.replace(/[^A-Za-z0-9]+/g, '-').replace(/^-|-$/g, '').toLowerCase();
    const cid = `res_${seriesSlug || 'series'}_s${seasonNo}`;

    const ownNames = new Set(v.rows.map((x) => x['集名']));
    const phases = new Set();
    for (const sr of scheduleRows) if (ownNames.has(sr['集名'])) phases.add(sr['阶段']);
    const sortedPhases = [...phases].sort();
    const levelId = levelByCode.get(sortedPhases[0] || 'P1') || 1;

    const coverFile = d.c ? findIn(d.c, v.rows[0]['集名']) : null;

    db.prepare(
      `INSERT INTO contents
         (id, family_id, type, title, subtitle, description, cover_url, level_id,
          content_role, language, category, tags, status, created_at, updated_at)
       VALUES (?, ?, 'video', ?, ?, '', ?, ?, 'core', 'en', ?, '', 'active', ?, ?)
       ON CONFLICT(id) DO UPDATE SET
         title=excluded.title, subtitle=excluded.subtitle, cover_url=excluded.cover_url,
         level_id=excluded.level_id, category=excluded.category, updated_at=excluded.updated_at`,
    ).run(
      cid, family.id, v.series, v.season,
      coverFile ? toUrl2(coverFile.rawPath) : '',
      levelId, v.series, now, now,
    );
    nContent++;

    let sort = 1;
    for (const r of v.rows) {
      const title = r['集名'];
      const vf = d.v ? findIn(d.v, title) : null;
      if (!vf) continue;

      const epId = 'res_ep_' + (r['视频ID'] || `${cid}_${sort}`);
      const sf = d.s ? findIn(d.s, title) : null;
      const cf = d.c ? findIn(d.c, title) : null;

      db.prepare(
        `INSERT INTO episodes
           (id, content_id, title, episode_no, duration_sec, media_path, media_url,
            cover_url, subtitle_url, sort, status, created_at)
         VALUES (?, ?, ?, ?, 0, NULL, ?, ?, ?, ?, 'active', ?)
         ON CONFLICT(id) DO UPDATE SET
           title=excluded.title, media_url=excluded.media_url,
           cover_url=excluded.cover_url, subtitle_url=excluded.subtitle_url, sort=excluded.sort`,
      ).run(
        epId, cid, title, sort,
        toUrl2(vf.rawPath),
        cf ? toUrl2(cf.rawPath) : '',
        sf ? toUrl2(sf.rawPath) : '',
        sort, now,
      );
      nEpisode++;

      if (sf) {
        db.prepare(
          `INSERT INTO episode_subtitles (id, episode_id, lang, label, url, is_default, created_at)
           VALUES (?, ?, 'en', 'English', ?, 1, ?)
           ON CONFLICT(id) DO UPDATE SET url=excluded.url`,
        ).run(`res_sub_${r['视频ID'] || sort}`, epId, toUrl2(sf.rawPath), now);
        nSub++;
      }

      db.prepare(
        `INSERT INTO episode_media
           (id, episode_id, line_no, line_name, quality, width_px, height_px, bitrate_kbps,
            audio_track, audio_track_name, media_path, media_url, is_default, status, created_at)
         VALUES (?, ?, 1, '主线路', 'auto', 0, 0, 0, '', '', NULL, ?, 1, 'active', ?)
         ON CONFLICT(id) DO UPDATE SET media_url=excluded.media_url`,
      ).run(`res_media_${r['视频ID'] || sort}`, epId, toUrl2(vf.rawPath), now);
      nMedia++;
      sort++;
    }
  }

  /* 官方排课 */
  db.exec(`CREATE TABLE IF NOT EXISTS official_schedule (
    level_id INTEGER NOT NULL, day_no INTEGER NOT NULL, seq INTEGER NOT NULL,
    episode_id TEXT, episode_name TEXT NOT NULL DEFAULT '',
    series TEXT NOT NULL DEFAULT '', season TEXT NOT NULL DEFAULT '',
    total_min INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (level_id, day_no, seq))`);
  db.prepare('DELETE FROM official_schedule').run();
  const sIns = db.prepare(
    `INSERT OR REPLACE INTO official_schedule
       (level_id, day_no, seq, episode_id, episode_name, series, season, total_min)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
  );
  for (const r of scheduleRows) {
    const lv = levelByCode.get(r['阶段']);
    if (!lv) continue;
    const ep = db.prepare("SELECT id FROM episodes WHERE id LIKE 'res_ep_%' AND title = ?").get(r['集名']);
    sIns.run(lv, Number(r['天']) || 1, Number(r['序号']) || 1, ep?.id || null,
      r['集名'], r['系列'] || '', r['季'] || '', Number(r['当天总时长(分)']) || 0);
    nSched++;
  }

  /* 词卡 */
  const imgEntry = index[imgRoot];
  const audEntry = index[audRoot];
  for (const w of wordRows) {
    const phase = Number(w['phase_no']) || 1;
    const levelId = levelByCode.get(`P${phase}`);
    if (!levelId) continue;
    const text = (w['word'] || '').trim();
    if (!text) continue;

    const slug = text.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || `w${nWord}`;
    const id = `res_word_${slug}`;

    const img = imgEntry ? findIn(imgRoot, text) : null;
    const aud = audEntry ? findIn(audRoot, text) : null;

    let atSec = 0;
    const tm = (w['times'] || '').match(/^(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})/);
    if (tm) atSec = Number(tm[1]) * 3600 + Number(tm[2]) * 60 + Number(tm[3]);

    db.prepare(
      `INSERT INTO words
         (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
          image_url, audio_url, level_id, content_id, episode_id, at_sec,
          category, status, created_at, updated_at)
       VALUES (?, ?, ?, ?, '', ?, '', '', ?, ?, ?, NULL, NULL, ?, ?, 'active', ?, ?)
       ON CONFLICT(id) DO UPDATE SET
         meaning=excluded.meaning, image_url=excluded.image_url, audio_url=excluded.audio_url,
         level_id=excluded.level_id, at_sec=excluded.at_sec, category=excluded.category,
         updated_at=excluded.updated_at`,
    ).run(
      id, family.id, w['type'] === '2' ? 'sentence' : 'word', text, w['word_cn'] || '',
      img ? toUrl2(img.rawPath) : '', aud ? toUrl2(aud.rawPath) : '',
      levelId, atSec, (w['cambridge_level'] || '官方词表').slice(0, 40), now, now,
    );
    db.prepare('INSERT OR IGNORE INTO word_levels (word_id, level_id) VALUES (?, ?)').run(id, levelId);
    nWord++;
  }

  db.exec('COMMIT');
} catch (e) {
  db.exec('ROLLBACK');
  console.error('写入失败，已回滚：', e.message);
  process.exit(1);
}

log('\n=== 已导入 ===');
log(`  contents  ${nContent}`);
log(`  episodes  ${nEpisode}`);
log(`  subtitles ${nSub}`);
log(`  media     ${nMedia}`);
log(`  words     ${nWord}`);
log(`  排课      ${nSched}`);

const chk = (l, s) => log(`  ${l.padEnd(24)} ${db.prepare(s).get().n}`);
log('\n校验：');
chk('res_ 内容', "SELECT COUNT(1) AS n FROM contents WHERE id LIKE 'res_%'");
chk('res_ 剧集', "SELECT COUNT(1) AS n FROM episodes WHERE id LIKE 'res_%'");
chk('res_ 字幕', "SELECT COUNT(1) AS n FROM episode_subtitles WHERE id LIKE 'res_%'");
chk('res_ 词', "SELECT COUNT(1) AS n FROM words WHERE id LIKE 'res_word_%'");
chk('排课已关联', 'SELECT COUNT(1) AS n FROM official_schedule WHERE episode_id IS NOT NULL');
