/**
 * 资源导入：manifest 解析、校验、落库。
 *
 * ## 设计前提
 *
 * 软件是**空架子**：默认不带任何内容。用户通过一份 manifest 告诉系统
 * 「我有哪些内容、文件在哪」，系统只负责按清单建记录。
 *
 * 不关心素材在哪：本地 NAS、网盘直链、局域网服务都行，只要 URL 能访问。
 *
 * ## manifest 格式
 *
 * {
 *   "version": 1,
 *   "name": "我家的资源库",
 *   "baseUrl": "https://nas.local/ukids/",
 *   "contents": [
 *     { "id": "sss-s1", "title": "...", "type": "video", "language": "en", "level": 1,
 *       "cover": "covers/x.jpg",
 *       "episodes": [
 *         { "title": "Baby Shark", "video": "v/x.mp4", "subtitle": "s/x.srt" }
 *       ] }
 *   ],
 *   "words": [
 *     { "text": "four", "meaning": "四", "level": 1, "image": "w/four.png", "audio": "w/four.mp3" }
 *   ],
 *   "schedule": [ { "level": 1, "day": 1, "seq": 1, "episode": "Baby Shark" } ]
 * }
 *
 * ## 关键原则
 *
 * 1. **先预览再导入**：preview 只解析检查，不写库。
 * 2. **不信任文件存在**：抽查媒体地址，缺失的记入 missing，但仍建内容壳。
 * 3. **幂等**：按 manifest 里的 id/title upsert，重复导入不产生重复。
 */
import fs from 'node:fs';
import path from 'node:path';

import { db } from './db.js';
import { nowIso } from './time.js';

const MAX_MANIFEST_BYTES = 8 * 1024 * 1024;

/* ================================================================== */
/* 解析与校验                                                          */
/* ================================================================== */

/** 把相对路径拼到 baseUrl 上；已是完整 URL 或 / 开头则原样/拼 origin。 */
export function resolveUrl(baseUrl, p) {
  const s = String(p || '').trim();
  if (!s) return '';
  if (/^https?:\/\//i.test(s)) return s;
  if (s.startsWith('/')) {
    try {
      const u = new URL(baseUrl);
      return u.origin + s;
    } catch {
      return s;
    }
  }
  if (!baseUrl) return s;
  return baseUrl.endsWith('/') ? baseUrl + s : `${baseUrl}/${s}`;
}

/** level 可以是 1 / "1" / "P1"，统一成 1–24；非法返回 null。 */
export function normalizeLevel(v) {
  if (v === undefined || v === null || v === '') return null;
  const s = String(v).trim().toUpperCase();
  const m = s.match(/^P?(\d{1,2})$/);
  if (!m) return null;
  const n = Number(m[1]);
  if (!Number.isInteger(n) || n < 1 || n > 24) return null;
  return n;
}

function zeroStats() {
  return { contents: 0, episodes: 0, words: 0, schedule: 0 };
}

export function slug(s) {
  return (
    String(s)
      .trim()
      .toLowerCase()
      .replace(/[^a-z0-9\u4e00-\u9fa5]+/g, '-')
      .replace(/^-|-$/g, '')
      .slice(0, 60) || 'item'
  );
}

/**
 * 解析 manifest 文本，返回结构化结果 + 校验问题。
 * @returns {{ok:boolean, errors:string[], warnings:string[], manifest:object|null, stats:object}}
 */
export function parseManifest(text) {
  const errors = [];
  const warnings = [];

  if (typeof text !== 'string' || !text.trim()) {
    return { ok: false, errors: ['manifest 是空的'], warnings, manifest: null, stats: zeroStats() };
  }
  if (Buffer.byteLength(text, 'utf8') > MAX_MANIFEST_BYTES) {
    return {
      ok: false,
      errors: [`manifest 太大（超过 ${MAX_MANIFEST_BYTES / 1024 / 1024}MB）`],
      warnings,
      manifest: null,
      stats: zeroStats(),
    };
  }

  let m;
  try {
    m = JSON.parse(text);
  } catch (e) {
    return { ok: false, errors: [`JSON 解析失败：${e.message}`], warnings, manifest: null, stats: zeroStats() };
  }
  if (!m || typeof m !== 'object' || Array.isArray(m)) {
    return { ok: false, errors: ['manifest 必须是一个 JSON 对象'], warnings, manifest: null, stats: zeroStats() };
  }

  if (m.version !== undefined && m.version !== 1) {
    errors.push(`不支持的 version：${m.version}（当前只支持 1）`);
  }

  const baseUrl = String(m.baseUrl || '').trim();
  if (baseUrl && !/^https?:\/\//i.test(baseUrl)) {
    errors.push(`baseUrl 必须是 http(s) 地址，当前是「${baseUrl}」`);
  }

  const contents = Array.isArray(m.contents) ? m.contents : [];
  const words = Array.isArray(m.words) ? m.words : [];
  const schedule = Array.isArray(m.schedule) ? m.schedule : [];

  if (contents.length === 0 && words.length === 0) {
    warnings.push('manifest 里既没有 contents 也没有 words，导入后不会有任何内容。');
  }

  /* ---- contents ---- */
  const seenContentIds = new Set();
  // 剧集标题 → { contentId, where }
  //
  // 规范（见 docs/资源导入设计.md）：
  //   - 同一部内容（series+season）只写一次，剧集标题在其中唯一
  //   - 同一集要在多个阶段用时，**由 schedule 的 level 决定归哪个阶段**，
  //     而不是把同一集重复写进多个 content
  //   - 因此不同 content 之间允许出现同名剧集，但同一 content 内部不允许
  let episodeCount = 0;

  contents.forEach((c, ci) => {
    const where = `contents[${ci}]`;
    if (!c || typeof c !== 'object') {
      errors.push(`${where} 不是对象`);
      return;
    }
    const title = String(c.title || '').trim();
    if (!title) {
      errors.push(`${where} 缺少 title`);
      return;
    }
    const id = String(c.id || '').trim() || slug(title);
    if (seenContentIds.has(id)) {
      errors.push(`${where} 的 id「${id}」与前面重复`);
      return;
    }
    seenContentIds.add(id);

    if (c.type !== undefined && !['video', 'audio'].includes(c.type)) {
      errors.push(`${where} 的 type 只能是 video 或 audio`);
    }
    if (c.level !== undefined && normalizeLevel(c.level) === null) {
      errors.push(`${where} 的 level 非法：「${c.level}」（应为 1–24 或 P1–P24）`);
    }

    const eps = Array.isArray(c.episodes) ? c.episodes : [];
    if (eps.length === 0) warnings.push(`${where}「${title}」没有 episodes`);

    // 同一个 content 内部：剧集标题必须唯一（排课靠它定位）
    const localTitles = new Set();
    eps.forEach((e, ei) => {
      const w = `${where}.episodes[${ei}]`;
      if (!e || typeof e !== 'object') {
        errors.push(`${w} 不是对象`);
        return;
      }
      const et = String(e.title || '').trim();
      if (!et) {
        errors.push(`${w} 缺少 title`);
        return;
      }
      if (localTitles.has(et)) {
        errors.push(`${w} 剧集标题重复：「${et}」。同一部内容里剧集标题必须唯一`);
      } else {
        localTitles.add(et);
      }
      if (!e.video && !e.media) warnings.push(`${w}「${et}」没有 video 地址`);
      episodeCount++;
    });
  });

  /* ---- words ---- */
  const seenWords = new Set();
  words.forEach((w, wi) => {
    const where = `words[${wi}]`;
    if (!w || typeof w !== 'object') {
      errors.push(`${where} 不是对象`);
      return;
    }
    const text = String(w.text || '').trim();
    if (!text) {
      errors.push(`${where} 缺少 text`);
      return;
    }
    const key = text.toLowerCase();
    if (seenWords.has(key)) warnings.push(`${where}「${text}」与前面重复，会合并为一条`);
    seenWords.add(key);
    if (w.level !== undefined && normalizeLevel(w.level) === null) {
      errors.push(`${where} 的 level 非法：「${w.level}」`);
    }
  });

  /* ---- schedule ---- */
  // 排课条目用 content + episode 定位（因为不同内容里可能有同名剧集）。
  // content 可省略：省略时按 title 全局查找（要求唯一）。
  schedule.forEach((s, si) => {
    const where = `schedule[${si}]`;
    if (!s || typeof s !== 'object') {
      errors.push(`${where} 不是对象`);
      return;
    }
    if (normalizeLevel(s.level) === null) errors.push(`${where} 的 level 非法`);
    if (!Number.isFinite(Number(s.day)) || Number(s.day) < 1) {
      errors.push(`${where} 的 day 必须是正整数`);
    }
    const ep = String(s.episode || '').trim();
    if (!ep) {
      errors.push(`${where} 缺少 episode`);
      return;
    }
    const cRef = String(s.content || '').trim();
    if (cRef && !seenContentIds.has(cRef)) {
      warnings.push(`${where} 引用了未定义的内容「${cRef}」，该条目会被忽略`);
      return;
    }
    // 能定位到就 OK，否则给个警告（不阻断，因为可能在别的内容里）
    const found = contents.some((c) =>
      (c.episodes || []).some((e) => String(e.title || '').trim() === ep),
    );
    if (!found) warnings.push(`${where} 引用了未定义的剧集「${ep}」，该条目会被忽略`);
  });

  return {
    ok: errors.length === 0,
    errors,
    warnings,
    manifest: errors.length === 0 ? { ...m, baseUrl, contents, words, schedule } : null,
    stats: {
      contents: contents.length,
      episodes: episodeCount,
      words: words.length,
      schedule: schedule.length,
    },
  };
}

/* ================================================================== */
/* 媒体可达性检查                                                      */
/* ================================================================== */

export async function probeMedia(urls, { limit = 20, timeoutMs = 6000 } = {}) {
  const targets = urls.filter(Boolean).slice(0, limit);
  const results = [];
  for (const url of targets) {
    let ok = false;
    let status = 0;
    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), timeoutMs);
    try {
      let res = await fetch(url, { method: 'HEAD', signal: ac.signal }).catch(() => null);
      if (!res || res.status >= 400) {
        res = await fetch(url, { method: 'GET', headers: { Range: 'bytes=0-0' }, signal: ac.signal }).catch(
          () => null,
        );
      }
      status = res?.status ?? 0;
      ok = status >= 200 && status < 400;
    } catch {
      ok = false;
      status = 0;
    } finally {
      clearTimeout(timer);
    }
    results.push({ url, ok, status, label: decodeURIComponent(url.split('/').pop() || url) });
  }
  return results;
}

/** 从 manifest 收集所有媒体地址（用于可达性检查）。 */
export function collectMediaUrls(manifest, { limit = 200 } = {}) {
  const baseUrl = manifest.baseUrl || '';
  const urls = [];
  for (const c of manifest.contents || []) {
    if (urls.length >= limit) break;
    for (const e of c.episodes || []) {
      if (urls.length >= limit) break;
      urls.push(resolveUrl(baseUrl, e.video || e.media || e.mediaUrl));
    }
  }
  for (const w of manifest.words || []) {
    if (urls.length >= limit) break;
    const img = resolveUrl(baseUrl, w.image || w.imageUrl);
    const aud = resolveUrl(baseUrl, w.audio || w.audioUrl);
    if (img) urls.push(img);
    if (aud) urls.push(aud);
  }
  return urls.filter(Boolean);
}

/* ================================================================== */
/* 导入                                                                */
/* ================================================================== */

export function importManifest(familyId, manifest, { sourceId = '' } = {}) {
  const now = nowIso();
  const baseUrl = manifest.baseUrl || '';
  const tag = `source:${sourceId || 'manual'}`;

  const levelByCode = new Map(
    db.prepare('SELECT id, external_code FROM levels').all().map((l) => [l.external_code, l.id]),
  );
  const levelIdFor = (n) => {
    const num = normalizeLevel(n);
    return num ? levelByCode.get(`P${num}`) || null : null;
  };

  let nContent = 0;
  let nEpisode = 0;
  let nWord = 0;
  let nSchedule = 0;

  // 剧集定位表：
  //   `contentId::title` → episodeId（精确匹配）
  //   `::title`          → episodeId（仅当全局唯一时有效）
  const epIndex = new Map();
  /**
   * 登记剧集以便排课定位。
   *
   * @param key    内容引用（manifest 里的 id，或写入库的完整 id）
   * @param title  剧集标题
   * @param epId   剧集 id
   * @param global 是否同时写全局键（默认 true，同一集只调一次）
   *
   * 为什么要 global 参数：同一个剧集会用两种 key 登记（localId 和完整 cid），
   * 如果两次都写全局键，第二次会把自己置成“重名”而失效。
   */
  const recordEp = (key, title, epId, global = true) => {
    epIndex.set(`${key}::${title}`, epId);
    if (!global) return;
    const g = `::${title}`;
    if (epIndex.has(g)) epIndex.set(g, null); // 真重名 → 全局查找失效
    else epIndex.set(g, epId);
  };

  db.exec('BEGIN');
  try {
    for (const c of manifest.contents || []) {
      const title = String(c.title || '').trim();
      const localId = String(c.id || '').trim() || slug(title);
      const cid = `rs_${sourceId || 'm'}_${localId}`;
      const levelId = levelIdFor(c.level) || levelByCode.get('P1') || 1;
      const type = c.type === 'audio' ? 'audio' : 'video';
      const coverUrl = resolveUrl(baseUrl, c.cover || c.coverUrl);

      db.prepare(
        `INSERT INTO contents
           (id, family_id, type, title, subtitle, description, cover_url, level_id,
            content_role, language, category, tags, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'core', ?, ?, ?, 'active', ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           title=excluded.title, subtitle=excluded.subtitle, cover_url=excluded.cover_url,
           level_id=excluded.level_id, language=excluded.language,
           category=excluded.category, tags=excluded.tags, updated_at=excluded.updated_at`,
      ).run(
        cid,
        familyId,
        type,
        title,
        String(c.subtitle || '').trim(),
        String(c.description || '').trim(),
        coverUrl,
        levelId,
        String(c.language || 'en').trim() || 'en',
        String(c.category || title).trim(),
        tag,
        now,
        now,
      );
      nContent++;

      let sort = 1;
      for (const e of c.episodes || []) {
        const et = String(e.title || '').trim();
        if (!et) continue;
        const videoUrl = resolveUrl(baseUrl, e.video || e.media || e.mediaUrl);
        const subUrl = resolveUrl(baseUrl, e.subtitle || e.subtitleUrl);
        const epCover = resolveUrl(baseUrl, e.cover || e.coverUrl) || coverUrl;
        const epId = `rs_ep_${sourceId || 'm'}_${slug(et)}`;

        db.prepare(
          `INSERT INTO episodes
             (id, content_id, title, episode_no, duration_sec, media_path, media_url,
              cover_url, subtitle_url, sort, status, created_at)
           VALUES (?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, 'active', ?)
           ON CONFLICT(id) DO UPDATE SET
             content_id=excluded.content_id, title=excluded.title,
             media_url=excluded.media_url, cover_url=excluded.cover_url,
             subtitle_url=excluded.subtitle_url, duration_sec=excluded.duration_sec,
             sort=excluded.sort`,
        ).run(epId, cid, et, sort, Number(e.durationSec) || 0, videoUrl, epCover, subUrl, sort, now);
        recordEp(cid, et, epId, true);
        recordEp(localId, et, epId, false);
        nEpisode++;

        if (subUrl) {
          const subId = `rs_sub_${sourceId || 'm'}_${slug(et)}`;
          db.prepare(
            `INSERT INTO episode_subtitles (id, episode_id, lang, label, url, is_default, created_at)
             VALUES (?, ?, ?, ?, ?, 1, ?)
             ON CONFLICT(id) DO UPDATE SET url=excluded.url, lang=excluded.lang, label=excluded.label`,
          ).run(
            subId,
            epId,
            String(e.subtitleLang || 'en'),
            String(e.subtitleLabel || '字幕'),
            subUrl,
            now,
          );
        }
        sort++;
      }
    }

    for (const w of manifest.words || []) {
      const text = String(w.text || '').trim();
      if (!text) continue;
      const wid = `rs_w_${sourceId || 'm'}_${slug(text)}`;
      const levelId = levelIdFor(w.level) || levelByCode.get('P1') || 1;

      db.prepare(
        `INSERT INTO words
           (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
            image_url, audio_url, level_id, content_id, episode_id, at_sec,
            category, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?, 'active', ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           phonetic=excluded.phonetic, meaning=excluded.meaning,
           example=excluded.example, example_meaning=excluded.example_meaning,
           image_url=excluded.image_url, audio_url=excluded.audio_url,
           level_id=excluded.level_id, at_sec=excluded.at_sec,
           category=excluded.category, updated_at=excluded.updated_at`,
      ).run(
        wid,
        familyId,
        w.kind === 'sentence' || w.type === 2 ? 'sentence' : 'word',
        text,
        String(w.phonetic || '').trim(),
        String(w.meaning || w.word_cn || '').trim(),
        String(w.example || '').trim(),
        String(w.exampleMeaning || '').trim(),
        resolveUrl(baseUrl, w.image || w.imageUrl),
        resolveUrl(baseUrl, w.audio || w.audioUrl),
        levelId,
        Number(w.atSec) || 0,
        String(w.cambridge || w.category || '导入').slice(0, 40),
        now,
        now,
      );

      db.prepare('INSERT OR IGNORE INTO word_levels (word_id, level_id) VALUES (?, ?)').run(wid, levelId);
      nWord++;
    }

    if (Array.isArray(manifest.schedule) && manifest.schedule.length > 0) {
      db.exec(`CREATE TABLE IF NOT EXISTS official_schedule (
        level_id INTEGER NOT NULL, day_no INTEGER NOT NULL, seq INTEGER NOT NULL,
        episode_id TEXT, episode_name TEXT NOT NULL DEFAULT '',
        series TEXT NOT NULL DEFAULT '', season TEXT NOT NULL DEFAULT '',
        total_min INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (level_id, day_no, seq))`);
      const ins = db.prepare(
        `INSERT OR REPLACE INTO official_schedule
           (level_id, day_no, seq, episode_id, episode_name, series, season, total_min)
         VALUES (?, ?, ?, ?, ?, '', '', ?)`,
      );
      for (const s of manifest.schedule) {
        const levelId = levelIdFor(s.level);
        if (!levelId) continue;
        const epName = String(s.episode || '').trim();
        const cRef = String(s.content || '').trim();

        // 定位顺序：content+title（精确）→ title（全局唯一）
        let epId = null;
        if (cRef) epId = epIndex.get(`${cRef}::${epName}`) || null;
        if (!epId) epId = epIndex.get(`::${epName}`) || null;
        if (!epId) {
          if (process.env.RES_DEBUG) {
            console.log(`[resources] 排课定位失败: level=${s.level} episode="${epName}" content="${cRef}"`);
            console.log(`[resources] 已注册的键: ${[...epIndex.keys()].slice(0, 10).join(' | ')}`);
          }
          continue;
        }

        ins.run(levelId, Number(s.day) || 1, Number(s.seq) || 1, epId, epName, Number(s.totalMin) || 0);
        nSchedule++;
      }
    }

    db.exec('COMMIT');
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }

  return { contents: nContent, episodes: nEpisode, words: nWord, schedule: nSchedule };
}

/* ================================================================== */
/* 资源源管理                                                          */
/* ================================================================== */

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

function serializeSource(row) {
  return {
    id: row.id,
    name: row.name,
    kind: row.kind,
    url: row.url,
    baseUrl: row.base_url,
    lastSyncedAt: row.last_synced_at,
    lastError: row.last_error,
    contentCount: row.content_count,
    episodeCount: row.episode_count,
    wordCount: row.word_count,
    createdAt: row.created_at,
  };
}

export function listSources(familyId) {
  return db
    .prepare("SELECT * FROM resource_sources WHERE family_id = ? AND status = 'active' ORDER BY created_at DESC")
    .all(familyId)
    .map(serializeSource);
}

export function getSource(id, familyId) {
  const row = db
    .prepare("SELECT * FROM resource_sources WHERE id = ? AND family_id = ? AND status = 'active'")
    .get(id, familyId);
  return row ? serializeSource(row) : null;
}

export function createSource(familyId, { name, kind = 'remote', url = '', baseUrl = '' }) {
  const id = uid('src');
  const now = nowIso();
  db.prepare(
    `INSERT INTO resource_sources
       (id, family_id, name, kind, url, base_url, status, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?)`,
  ).run(id, familyId, String(name || '未命名资源源').slice(0, 60), kind, url, baseUrl, now, now);
  return getSource(id, familyId);
}

export function updateSourceSync(id, familyId, { error = '', counts = null }) {
  const now = nowIso();
  if (counts) {
    db.prepare(
      `UPDATE resource_sources SET last_synced_at = ?, last_error = ?,
         content_count = ?, episode_count = ?, word_count = ?, updated_at = ?
       WHERE id = ? AND family_id = ?`,
    ).run(now, error, counts.contents || 0, counts.episodes || 0, counts.words || 0, now, id, familyId);
  } else {
    db.prepare('UPDATE resource_sources SET last_error = ?, updated_at = ? WHERE id = ? AND family_id = ?').run(
      error,
      now,
      id,
      familyId,
    );
  }
}

export function archiveSource(id, familyId) {
  const now = nowIso();
  const r = db
    .prepare("UPDATE resource_sources SET status = 'archived', updated_at = ? WHERE id = ? AND family_id = ?")
    .run(now, id, familyId);
  return r.changes > 0;
}

/** 删除某源导入的所有内容与词。 */
export function purgeSourceData(id, familyId) {
  const tag = `source:${id}`;
  const eps = db
    .prepare(
      `SELECT e.id FROM episodes e JOIN contents c ON c.id = e.content_id
       WHERE c.family_id = ? AND c.tags = ?`,
    )
    .all(familyId, tag)
    .map((r) => r.id);

  const words = db
    .prepare('SELECT id FROM words WHERE family_id = ? AND id LIKE ?')
    .all(familyId, `rs_w_${id}_%`)
    .map((r) => r.id);

  db.exec('BEGIN');
  try {
    for (const epId of eps) {
      db.prepare('DELETE FROM episode_subtitles WHERE episode_id = ?').run(epId);
      db.prepare('DELETE FROM episode_media WHERE episode_id = ?').run(epId);
      db.prepare('DELETE FROM watch_progress WHERE episode_id = ?').run(epId);
      db.prepare('DELETE FROM history WHERE episode_id = ?').run(epId);
      db.prepare('DELETE FROM official_schedule WHERE episode_id = ?').run(epId);
    }
    db.prepare(
      `DELETE FROM episodes WHERE content_id IN
         (SELECT id FROM contents WHERE family_id = ? AND tags = ?)`,
    ).run(familyId, tag);
    db.prepare('DELETE FROM contents WHERE family_id = ? AND tags = ?').run(familyId, tag);

    for (const wid of words) {
      db.prepare('DELETE FROM word_levels WHERE word_id = ?').run(wid);
      db.prepare('DELETE FROM word_progress WHERE word_id = ?').run(wid);
      db.prepare('DELETE FROM word_favorites WHERE word_id = ?').run(wid);
      db.prepare('DELETE FROM words WHERE id = ?').run(wid);
    }

    db.exec('COMMIT');
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }

  return { episodes: eps.length, words: words.length };
}

/* ================================================================== */
/* 从 URL 拉 manifest                                                  */
/* ================================================================== */

export async function fetchManifestFromUrl(url, { timeoutMs = 20000 } = {}) {
  if (!/^https?:\/\//i.test(url)) throw new Error('地址必须是 http(s) 开头');
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), timeoutMs);
  try {
    const res = await fetch(url, { signal: ac.signal });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const text = await res.text();
    if (Buffer.byteLength(text, 'utf8') > MAX_MANIFEST_BYTES) {
      throw new Error(`manifest 太大（超过 ${MAX_MANIFEST_BYTES / 1024 / 1024}MB）`);
    }
    return text;
  } finally {
    clearTimeout(timer);
  }
}

/* ================================================================== */
/* 本地 manifest 目录                                                  */
/* ================================================================== */

/** 读取 server/data/imports 下的 manifest 文件（如果存在）。 */
export function listLocalManifests() {
  const dir = path.resolve(process.cwd(), 'data', 'imports');
  if (!fs.existsSync(dir)) return [];
  return fs
    .readdirSync(dir)
    .filter((f) => f.toLowerCase().endsWith('.json'))
    .map((f) => {
      const p = path.join(dir, f);
      return { file: f, path: p, size: fs.statSync(p).size };
    });
}
