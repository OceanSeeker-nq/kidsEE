#!/usr/bin/env node
/**
 * 手动内容导入器：CSV -> sprout.db
 *
 * 你在小小优趣 App 里看到的片单，按模板手抄成 CSV，这个脚本负责合并成
 * 内容条目（contents）和剧集（episodes）写进家庭版数据库。
 *
 * 用法：
 *   node tools/import-content.js data/import-template.csv               # 预演，只打印不写库
 *   node tools/import-content.js data/import-template.csv --apply       # 真正写入
 *   node tools/import-content.js my.csv --apply --allow-missing-media   # 缺媒体文件也写入（标记为 draft）
 *
 * CSV 每一行 = 一集。series_title 相同的行会合并成一个内容条目。
 * 必需列：series_title, type, level, role, episode_title
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { DB_PATH, DATA_DIR } from '../src/config.js';

const MEDIA_ROOT = path.join(DATA_DIR, 'media');
const REQUIRED = ['series_title', 'type', 'level', 'role', 'episode_title'];

const args = process.argv.slice(2);
const flags = new Set(args.filter((a) => a.startsWith('--')));
const csvPath = args.find((a) => !a.startsWith('--'));
const apply = flags.has('--apply');
const allowMissingMedia = flags.has('--allow-missing-media');

if (!csvPath) {
  console.error('用法: node tools/import-content.js <file.csv> [--apply] [--allow-missing-media]');
  process.exit(2);
}

/* ---------- CSV ---------- */

function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (inQuotes) {
      if (ch === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i += 1;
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
  if (field.length || row.length) {
    row.push(field);
    rows.push(row);
  }
  return rows.filter((r) => r.some((c) => c.trim() !== ''));
}

const COLUMN_ALIASES = {
  series_slug: ['series_slug', '系列slug', '系列id', 'slug'],
  series_title: ['series_title', '系列名', '系列', '名称'],
  series_title_en: ['series_title_en', '系列英文名', '英文名'],
  type: ['type', '类型'],
  level: ['level', '等级', '阶段'],
  role: ['role', '角色'],
  category: ['category', '分类'],
  episode_no: ['episode_no', '集号'],
  episode_title: ['episode_title', '集名', '剧集名'],
  duration_sec: ['duration_sec', '时长秒', '时长'],
  media_file: ['media_file', '媒体文件', '视频文件', '音频文件'],
  cover_file: ['cover_file', '封面文件', '封面'],
  description: ['description', '简介', '描述'],
  language: ['language', '语言'],
};

function headerIndex(header) {
  const raw = header.map((h) => h.trim().toLowerCase().replace(/^﻿/, ''));
  const map = new Map();
  for (const [canonical, aliases] of Object.entries(COLUMN_ALIASES)) {
    for (const alias of aliases) {
      const i = raw.indexOf(alias.toLowerCase());
      if (i !== -1) {
        map.set(canonical, i);
        break;
      }
    }
  }
  return map;
}

function cell(row, map, name) {
  const i = map.get(name);
  return i === undefined ? '' : (row[i] ?? '').trim();
}

/* ---------- helpers ---------- */

function slugKey(seriesSlug, seriesTitle) {
  if (seriesSlug) {
    return seriesSlug
      .toLowerCase()
      .replace(/[^a-z0-9-_]+/g, '-')
      .replace(/^-+|-+$/g, '');
  }
  return `s${crypto.createHash('sha1').update(seriesTitle).digest('hex').slice(0, 10)}`;
}

function normalizeMedia(value, type) {
  if (!value) return null;
  const v = value.replace(/\\/g, '/').replace(/^\/+/, '');
  if (/^https?:\/\//i.test(v)) return v;
  if (v.includes('/')) return v;
  return `${type === 'video' ? 'videos' : 'audio'}/${v}`;
}

function normalizeCover(value) {
  if (!value) return '';
  const v = value.replace(/\\/g, '/').replace(/^\/+/, '');
  if (/^https?:\/\//i.test(v)) return v;
  return v.includes('/') ? v : `covers/${v}`;
}

function isRemote(value) {
  return /^https?:\/\//i.test(value || '');
}

function mediaExists(rel) {
  if (!rel || isRemote(rel)) return true;
  return fs.existsSync(path.join(MEDIA_ROOT, rel));
}

/* ---------- read & validate ---------- */

if (!fs.existsSync(csvPath)) {
  console.error(`找不到文件: ${csvPath}`);
  process.exit(2);
}

const rows = parseCsv(fs.readFileSync(csvPath, 'utf8').replace(/^﻿/, ''));
if (rows.length < 2) {
  console.error('CSV 里没有数据行。');
  process.exit(2);
}

const header = headerIndex(rows[0]);
const missingColumns = REQUIRED.filter((c) => !header.has(c));
if (missingColumns.length) {
  console.error(`CSV 缺少必需列: ${missingColumns.join(', ')}`);
  process.exit(2);
}

const series = new Map();
const errors = [];
const warnings = [];

for (let i = 1; i < rows.length; i += 1) {
  const row = rows[i];
  const line = i + 1;
  const type = cell(row, header, 'type').toLowerCase();
  const role = cell(row, header, 'role').toLowerCase();
  const level = Number(cell(row, header, 'level'));
  const seriesTitle = cell(row, header, 'series_title');
  const episodeTitle = cell(row, header, 'episode_title');

  if (!['video', 'audio'].includes(type)) {
    errors.push(`第 ${line} 行: type 必须是 video 或 audio，收到 "${type}"`);
    continue;
  }
  if (!['core', 'expand'].includes(role)) {
    errors.push(`第 ${line} 行: role 必须是 core 或 expand，收到 "${role}"`);
    continue;
  }
  if (!Number.isInteger(level) || level < 1 || level > 24) {
    errors.push(`第 ${line} 行: level 必须是 1-24 的整数，收到 "${cell(row, header, 'level')}"`);
    continue;
  }
  if (!seriesTitle) {
    errors.push(`第 ${line} 行: series_title 为空`);
    continue;
  }
  if (!episodeTitle) {
    errors.push(`第 ${line} 行: episode_title 为空`);
    continue;
  }

  const key = slugKey(cell(row, header, 'series_slug'), seriesTitle);
  if (!key) {
    errors.push(`第 ${line} 行: series_slug 无法生成有效 id，请手填一个英文 slug`);
    continue;
  }

  if (!series.has(key)) {
    series.set(key, {
      key,
      title: seriesTitle,
      titleEn: cell(row, header, 'series_title_en'),
      type,
      level,
      role,
      category: cell(row, header, 'category') || '启蒙',
      description: cell(row, header, 'description'),
      cover: normalizeCover(cell(row, header, 'cover_file')),
      language: cell(row, header, 'language') || 'zh',
      episodes: [],
    });
  }

  const item = series.get(key);
  if (item.type !== type) {
    errors.push(`第 ${line} 行: 同一系列的 type 不一致`);
    continue;
  }

  const episodeNoRaw = cell(row, header, 'episode_no');
  const episodeNo = episodeNoRaw ? Number(episodeNoRaw) : item.episodes.length + 1;
  if (!Number.isInteger(episodeNo) || episodeNo < 1) {
    errors.push(`第 ${line} 行: episode_no 必须是正整数`);
    continue;
  }

  const durationRaw = cell(row, header, 'duration_sec');
  const duration = durationRaw ? Number(durationRaw) : 0;
  if (!Number.isFinite(duration) || duration < 0) {
    errors.push(`第 ${line} 行: duration_sec 必须是非负数字`);
    continue;
  }
  if (!duration) warnings.push(`第 ${line} 行: duration_sec 为空，按 0 处理，计划时长会不准`);

  item.episodes.push({
    line,
    episodeNo,
    title: episodeTitle,
    duration,
    media: normalizeMedia(cell(row, header, 'media_file'), type),
  });
}

if (errors.length) {
  console.error('发现错误，未写入任何数据：');
  for (const e of errors) console.error(`  - ${e}`);
  process.exit(1);
}

/* ---------- database ---------- */

const db = new DatabaseSync(DB_PATH);
db.exec('PRAGMA foreign_keys = ON;');
db.exec('PRAGMA busy_timeout = 5000;');

const family = db.prepare('SELECT id FROM families LIMIT 1').get();
if (!family) {
  console.error('数据库还没初始化。先运行一次 `npm start`，让服务建库后再导入。');
  process.exit(1);
}

const levelRows = new Map(
  db.prepare('SELECT id, age_min, age_max FROM levels').all().map((r) => [r.id, r]),
);

const now = new Date().toISOString();
let seriesCount = 0;
let episodeCount = 0;
let skippedSeries = 0;
const skippedDetails = [];

const upsertContent = db.prepare(`
  INSERT INTO contents (id, family_id, type, title, subtitle, description, cover_url, level_id,
    content_role, age_min, age_max, language, difficulty, category, tags, status, featured, created_at, updated_at)
  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '', ?, ?, ?, ?)
  ON CONFLICT(id) DO UPDATE SET
    type = excluded.type,
    title = excluded.title,
    subtitle = excluded.subtitle,
    description = excluded.description,
    cover_url = excluded.cover_url,
    level_id = excluded.level_id,
    content_role = excluded.content_role,
    category = excluded.category,
    status = excluded.status,
    featured = excluded.featured,
    updated_at = excluded.updated_at
`);

const upsertEpisode = db.prepare(`
  INSERT INTO episodes (id, content_id, title, episode_no, duration_sec, media_path, media_url,
    cover_url, sort, status, created_at)
  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ON CONFLICT(id) DO UPDATE SET
    title = excluded.title,
    episode_no = excluded.episode_no,
    duration_sec = excluded.duration_sec,
    media_path = excluded.media_path,
    media_url = excluded.media_url,
    cover_url = excluded.cover_url,
    sort = excluded.sort,
    status = excluded.status
`);

db.exec('BEGIN');
try {
  for (const item of series.values()) {
    const level = levelRows.get(item.level);
    if (!level) {
      errors.push(`系列「${item.title}」: level ${item.level} 不存在`);
      continue;
    }

    const missing = item.episodes.filter((ep) => !mediaExists(ep.media));
    const usable = allowMissingMedia
      ? item.episodes
      : item.episodes.filter((ep) => mediaExists(ep.media));

    if (!usable.length) {
      skippedSeries += 1;
      skippedDetails.push(`「${item.title}」全部 ${item.episodes.length} 集缺媒体文件`);
      continue;
    }
    if (missing.length) {
      warnings.push(
        `系列「${item.title}」有 ${missing.length} 集缺媒体文件${allowMissingMedia ? '，按 draft 写入' : '，已跳过'}`,
      );
    }

    const contentId = `cnt_${item.key}`;
    const coverUrl = item.cover
      ? isRemote(item.cover)
        ? item.cover
        : `/media/${item.cover}`
      : '';
    const hasMissing = missing.length > 0;

    upsertContent.run(
      contentId,
      family.id,
      item.type,
      item.title,
      item.titleEn,
      item.description,
      coverUrl,
      item.level,
      item.role,
      level.age_min,
      level.age_max,
      item.language,
      Math.min(5, Math.max(1, Math.ceil(item.level / 5))),
      item.category,
      hasMissing ? 'draft' : 'active',
      item.role === 'core' ? 1 : 0,
      now,
      now,
    );
    seriesCount += 1;

    for (const ep of usable) {
      const remote = isRemote(ep.media);
      upsertEpisode.run(
        `ep_${item.key}_${ep.episodeNo}`,
        contentId,
        ep.title,
        ep.episodeNo,
        ep.duration,
        remote ? null : ep.media,
        remote ? ep.media : null,
        coverUrl,
        ep.episodeNo,
        hasMissing ? 'archived' : 'active',
        now,
      );
      episodeCount += 1;
    }
  }

  if (errors.length) throw new Error('校验失败');

  if (apply) {
    db.exec('COMMIT');
  } else {
    db.exec('ROLLBACK');
  }
} catch (err) {
  db.exec('ROLLBACK');
  console.error('导入中止：');
  for (const e of errors) console.error(`  - ${e}`);
  console.error(`  ${err.message}`);
  process.exit(1);
}

/* ---------- report ---------- */

console.log(`\n${apply ? '已写入' : '预演（未写库）'}：${seriesCount} 个系列 / ${episodeCount} 集`);
if (skippedSeries) {
  console.log(`跳过 ${skippedSeries} 个系列：`);
  for (const d of skippedDetails) console.log(`  - ${d}`);
}
if (warnings.length) {
  console.log('\n提醒：');
  for (const w of warnings) console.log(`  - ${w}`);
}
if (!apply) {
  console.log('\n确认无误后加 --apply 真正写入。');
}
