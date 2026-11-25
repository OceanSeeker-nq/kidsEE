/**
 * P1–P4 资源缺口精确审计。
 *
 * 逐条比对三份官方清单 vs 服务器实际文件，输出：
 *   1. 内容清单里有、服务器上没有的（缺视频/字幕/封面）
 *   2. 排课表引用了、但内容清单里没有的
 *   3. 服务器上有、内容清单里没登记的（多余文件）
 *   4. 词表词 vs 词卡图片/音频
 *
 * 全部用「服务器返回的真实路径」爬取，不自己拼，避免全角/编码问题。
 */
import { initializeDatabase } from '../src/db.js';

initializeDatabase();

const BASE = process.env.RES_BASE || 'http://127.0.0.1:8000';
const log = (...a) => console.log(...a);

const toUrl = (p) => BASE + p.replace(/#/g, '%23').replace(/ /g, '%20');

async function fetchText(url) {
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(30000) });
    return { status: res.status, text: await res.text() };
  } catch (e) {
    return { status: -1, text: '' };
  }
}

function hrefs(html) {
  return [...html.matchAll(/href="([^"]*)"/g)]
    .map((m) => m[1])
    .filter((h) => h && h !== '/' && !h.includes('..'));
}

/** 爬取目录，返回 Map<目录raw路径, Map<基名, 完整raw路径>> */
async function crawl(rawPath, acc, depth = 0) {
  if (depth > 3) return;
  const r = await fetchText(toUrl(rawPath + '/'));
  if (r.status !== 200) return;
  for (const href of hrefs(r.text)) {
    const child = href.startsWith('/') ? href : rawPath + '/' + href;
    if (child === rawPath || child === rawPath + '/') continue;
    if (/\.[a-z0-9]{2,5}$/i.test(child)) {
      const dir = child.slice(0, child.lastIndexOf('/'));
      const base = child.slice(child.lastIndexOf('/') + 1).replace(/\.[a-z0-9]+$/i, '');
      if (!acc.has(dir)) acc.set(dir, new Map());
      acc.get(dir).set(base, child);
    } else {
      await crawl(child, acc, depth + 1);
    }
  }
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

/* ============ 读清单 ============ */
const rootRes = await fetchText(toUrl('/'));
const rootNames = hrefs(rootRes.text);
const find = (kw) => rootNames.find((h) => h.includes(kw));

const manifestDir = find('清单');
async function fetchCsv(name) {
  const r = await fetchText(toUrl(`${manifestDir}/${name}`));
  if (r.status !== 200) throw new Error(`${name}: HTTP ${r.status}`);
  const rows = parseCsv(r.text);
  const header = rows[0].map((h) => h.replace(/^\uFEFF/, '').trim());
  return rows.slice(1).filter((x) => x.length > 1 && x.some((c) => c.trim()))
    .map((x) => { const o = {}; header.forEach((h, i) => (o[h] = (x[i] ?? '').trim())); return o; });
}

const contents = await fetchCsv('内容清单.csv');
const schedule = await fetchCsv('排课表.csv');
const words = await fetchCsv('词表.csv');

/* ============ 爬文件 ============ */
log('爬取服务器文件…');
const idx = new Map();
await crawl(find('视频'), idx);
await crawl(find('字幕'), idx);
await crawl(find('封面'), idx);
await crawl(find('词卡图片'), idx);
await crawl(find('词卡音频'), idx);
let totalFiles = 0;
for (const m of idx.values()) totalFiles += m.size;
log(`  共 ${idx.size} 个目录，${totalFiles} 个文件\n`);

/** 找 系列/季 对应的目录。
 *
 * 注意：crawl 存的 dir 不带前导 `/`，且季名前可能带空格，
 * 所以用「按 / 切分后比较末两段」而不是 includes。
 */
function findDir(kind, series, season) {
  const norm = (s) => s.replace(/\s+/g, '');
  for (const [dir, map] of idx) {
    const segs = dir.split('/').filter(Boolean).map((s) => decodeURIComponent(s));
    if (segs.length < 3) continue;
    // segs[0] 是 '01_视频' 这种带前缀的，用 includes 而不是相等
    if (!norm(segs[0]).includes(norm(kind))) continue;
    if (norm(segs[1]) !== norm(series)) continue;
    const segSeason = norm(segs[2]);
    const wantSeason = norm(season);
    if (segSeason === wantSeason) return map;
    if (segSeason.slice(0, 2) === wantSeason.slice(0, 2)) return map;
  }
  return null;
}

/** 宽松匹配文件基名 */
function pick(map, name) {
  if (!map) return null;
  const cands = [
    name,
    name.replace(/[?？]/g, '_'),
    name.replace(/[.。!！?？,，]+$/, ''),
    name.replace(/[?？]/g, '_').replace(/[.!！。]+$/, ''),
    name.replace(/\s+/g, ' '),          // 双空格 → 单空格
    name.replace(/\s+/g, ''),           // 去掉全部空格
  ];
  for (const c of cands) if (map.has(c)) return map.get(c);
  // 最后：忽略空格/标点后比对
  const norm = (s) => s.toLowerCase().replace(/[\s._\-'?!,()（）]/g, '');
  const target = norm(name);
  for (const [k, v] of map) if (norm(k) === target) return v;
  return null;
}

/* ============ 1. 内容清单 vs 服务器 ============ */
log('='.repeat(60));
log('1. 内容清单 110 条 vs 服务器文件');
log('='.repeat(60));

const missingVideo = [];
const missingSub = [];
const missingCover = [];

for (const c of contents) {
  const { '系列': s, '季': se, '集名': n, '阶段': p } = c;
  const vmap = findDir('视频', s, se);
  const smap = findDir('字幕', s, se);
  const cmap = findDir('封面', s, se);

  if (!pick(vmap, n)) missingVideo.push({ p, s, se, n });
  if (!pick(smap, n)) missingSub.push({ p, s, se, n });
  if (!pick(cmap, n)) missingCover.push({ p, s, se, n });
}

log(`\n【缺视频】${missingVideo.length} 条`);
for (const m of missingVideo) log(`  ${m.p}  ${m.s} / ${m.se} / ${m.n}`);

log(`\n【缺字幕】${missingSub.length} 条`);
for (const m of missingSub) log(`  ${m.p}  ${m.s} / ${m.se} / ${m.n}`);

log(`\n【缺封面】${missingCover.length} 条`);
for (const m of missingCover) log(`  ${m.p}  ${m.s} / ${m.se} / ${m.n}`);

/* ============ 2. 排课表 vs 内容清单 ============ */
log('\n' + '='.repeat(60));
log('2. 排课表 330 条 vs 内容清单');
log('='.repeat(60));
const contentSet = new Set(contents.map((c) => c['集名']));
const schedNames = new Set(schedule.map((s) => s['集名']));
const schedNotInContent = [...schedNames].filter((n) => !contentSet.has(n));
const contentNotInSched = [...contentSet].filter((n) => !schedNames.has(n));

log(`  排课引用但内容清单没有：${schedNotInContent.length}`);
schedNotInContent.forEach((n) => log(`    ✗ ${n}`));
log(`  内容清单有但排课没用到：${contentNotInSched.length}`);
contentNotInSched.forEach((n) => log(`    - ${n}`));

/* ============ 3. 服务器多余文件 ============ */
log('\n' + '='.repeat(60));
log('3. 服务器有、但内容清单没登记的文件');
log('='.repeat(60));
const contentNames = new Set(contents.map((c) => c['集名']));
let extraCount = 0;
for (const [dir, map] of idx) {
  const dec = decodeURIComponent(dir);
  if (!dec.includes('/01_视频/')) continue;
  const extras = [...map.keys()].filter((k) => {
    const norm = (x) => x.toLowerCase().replace(/[\s._\-'?!,()（）]/g, '');
    return ![...contentNames].some((n) => norm(n) === norm(k));
  });
  if (extras.length) {
    log(`  ${dec}: ${extras.length} 个`);
    extras.forEach((e) => log(`    + ${e}`));
    extraCount += extras.length;
  }
}
if (extraCount === 0) log('  无多余视频文件');

/* ============ 4. 词表 vs 词卡资源 ============ */
log('\n' + '='.repeat(60));
log('4. 词表 459 词 vs 词卡图片/音频');
log('='.repeat(60));
const imgMap = idx.get([...idx.keys()].find((k) => decodeURIComponent(k).includes('词卡图片')));
const audMap = idx.get([...idx.keys()].find((k) => decodeURIComponent(k).includes('词卡音频')));
log(`  图片文件 ${imgMap?.size ?? 0}，音频文件 ${audMap?.size ?? 0}`);

const wordNoImg = [];
const wordNoAud = [];
for (const w of words) {
  const t = (w['word'] || '').trim();
  if (!t) continue;
  if (!pick(imgMap, t)) wordNoImg.push(w);
  if (!pick(audMap, t)) wordNoAud.push(w);
}
log(`\n【缺图片】${wordNoImg.length} 个`);
wordNoImg.forEach((w) => log(`  P${w.phase_no}  ${w.word}（${w.word_cn}）`));
log(`\n【缺音频】${wordNoAud.length} 个`);
wordNoAud.forEach((w) => log(`  P${w.phase_no}  ${w.word}（${w.word_cn}）`));

/* ============ 5. 逐阶段汇总 ============ */
log('\n' + '='.repeat(60));
log('5. 逐阶段汇总');
log('='.repeat(60));
for (const p of ['P1', 'P2', 'P3', 'P4']) {
  const cs = contents.filter((c) => c['阶段'] === p);
  const mv = missingVideo.filter((m) => m.p === p).length;
  const ms = missingSub.filter((m) => m.p === p).length;
  const mc = missingCover.filter((m) => m.p === p).length;
  const ws = words.filter((w) => `P${w.phase_no}` === p).length;
  const wi = wordNoImg.filter((w) => `P${w.phase_no}` === p).length;
  const wa = wordNoAud.filter((w) => `P${w.phase_no}` === p).length;
  log(`  ${p}: 内容 ${cs.length} 条（缺视频 ${mv} / 缺字幕 ${ms} / 缺封面 ${mc}） 词 ${ws} 个（缺图 ${wi} / 缺音 ${wa}）`);
}

log('\n' + '='.repeat(60));
log('汇总');
log('='.repeat(60));
log(`  缺视频 ${missingVideo.length} / 缺字幕 ${missingSub.length} / 缺封面 ${missingCover.length}`);
log(`  词缺图 ${wordNoImg.length} / 缺音 ${wordNoAud.length}`);
log(`  排课引用不存在的内容 ${schedNotInContent.length}`);
log(`  服务器多余文件 ${extraCount}`);
