/**
 * 阶段 2：主题合集。
 *
 * 合集可以挂两样东西：
 *  - content（整部内容）—— 探索页点进去直接看这部剧
 *  - episode（单集）—— 更适合「主题精选」这种跨剧集混编
 * 家庭版权限过滤统一在这里做，保证合集不会泄露禁看/超级别内容。
 */
import { db } from './db.js';
import { nowIso } from './time.js';

function uid(prefix) {
  return `${prefix}_${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
}

export function serializeCollection(row, extra = {}) {
  if (!row) return null;
  return {
    id: row.id,
    title: row.title,
    subtitle: row.subtitle,
    description: row.description,
    coverUrl: row.cover_url,
    icon: row.icon,
    sort: row.sort,
    status: row.status,
    itemCount: row.item_count || 0,
    ...extra,
  };
}

/** 合集列表（管理端：含归档）。 */
export function listCollections(familyId, { includeArchived = false } = {}) {
  const rows = db
    .prepare(
      `SELECT c.*, (SELECT COUNT(*) FROM collection_items i WHERE i.collection_id = c.id) AS item_count
       FROM collections c
       WHERE c.family_id = ?${includeArchived ? '' : " AND c.status = 'active'"}
       ORDER BY c.sort, c.created_at`,
    )
    .all(familyId);
  return rows.map((r) => serializeCollection(r));
}

/**
 * 合集详情。传入 profile 时按该孩子的权限过滤条目。
 */
export function getCollection(collectionId, familyId, profile) {
  const row = db
    .prepare('SELECT * FROM collections WHERE id = ? AND family_id = ?')
    .get(collectionId, familyId);
  if (!row) return null;

  const items = db
    .prepare(
      `SELECT i.id AS item_id, i.sort AS item_sort, i.content_id, i.episode_id,
              c.id, c.title, c.subtitle, c.cover_url, c.level_id, c.language, c.type, c.status,
              c.form, c.content_role, c.category,
              l.external_code AS level_code,
              e.title AS episode_title, e.episode_no, e.duration_sec, e.cover_url AS episode_cover,
              e.status AS episode_status
       FROM collection_items i
       LEFT JOIN contents c ON c.id = i.content_id
       LEFT JOIN episodes e ON e.id = i.episode_id
       LEFT JOIN levels l ON l.id = c.level_id
       WHERE i.collection_id = ?
       ORDER BY i.sort, i.created_at`,
    )
    .all(collectionId);

  const filtered = items.filter((it) => {
    if (!it.id) return false;
    if (it.status !== 'active') return false;
    if (it.episode_id && it.episode_status !== 'active') return false;
    if (!profile) return true;
    // 仅英文
    if (isOnlyEnglish(profile) && !/en/i.test(String(it.language || ''))) return false;
    // 浏览级别限制
    if (isLevelLimited(profile) && Number(it.level_id || 0) > profile.current_level_id) return false;
    // 禁看内容
    if (restrictedIds(profile.id).includes(it.id)) return false;
    return true;
  });

  return serializeCollection(row, {
    itemCount: filtered.length,
    items: filtered.map((it) => ({
      itemId: it.item_id,
      contentId: it.id,
      episodeId: it.episode_id,
      title: it.episode_id ? `${it.title} · ${it.episode_title}` : it.title,
      subtitle: it.subtitle || '',
      coverUrl: it.episode_cover || it.cover_url || '',
      mediaType: it.type,
      levelId: it.level_id,
      levelCode: it.level_code,
      category: it.category,
      durationSec: it.duration_sec || 0,
      episodeNo: it.episode_no || 0,
    })),
  });
}

/* 与 learning.js 的权限判断保持一致，但避免循环依赖直接查库。 */
function isOnlyEnglish(profile) {
  const ps = db
    .prepare("SELECT value FROM profile_settings WHERE profile_id = ? AND key = 'only_english'")
    .get(profile.id);
  if (ps) return ps.value === '1' || ps.value === 'true';
  const fs = db
    .prepare("SELECT value FROM settings WHERE family_id = ? AND key = 'only_english'")
    .get(profile.family_id);
  return fs ? fs.value === '1' || fs.value === 'true' : false;
}

function isLevelLimited(profile) {
  const row = db
    .prepare("SELECT value FROM settings WHERE family_id = ? AND key = 'limit_level_browse'")
    .get(profile.family_id);
  return row ? row.value === '1' || row.value === 'true' : false;
}

function restrictedIds(profileId) {
  return db
    .prepare('SELECT content_id FROM content_restrictions WHERE profile_id = ?')
    .all(profileId)
    .map((r) => r.content_id);
}

export function createCollection(familyId, body) {
  const now = nowIso();
  const id = uid('col');
  const maxSort =
    db.prepare('SELECT COALESCE(MAX(sort), 0) AS n FROM collections WHERE family_id = ?').get(familyId).n;
  db.prepare(
    `INSERT INTO collections (id, family_id, title, subtitle, description, cover_url, icon, sort, status, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?)`,
  ).run(
    id,
    familyId,
    String(body.title || '').trim(),
    String(body.subtitle || '').trim(),
    String(body.description || '').trim(),
    String(body.coverUrl || '').trim(),
    String(body.icon || '').trim(),
    Number.isFinite(Number(body.sort)) ? Number(body.sort) : maxSort + 10,
    now,
    now,
  );
  return db.prepare('SELECT * FROM collections WHERE id = ?').get(id);
}

export function updateCollection(collectionId, familyId, body) {
  const row = db
    .prepare('SELECT * FROM collections WHERE id = ? AND family_id = ?')
    .get(collectionId, familyId);
  if (!row) return null;
  const map = {
    title: 'title',
    subtitle: 'subtitle',
    description: 'description',
    coverUrl: 'cover_url',
    icon: 'icon',
    sort: 'sort',
    status: 'status',
  };
  const fields = [];
  const params = [];
  for (const [key, col] of Object.entries(map)) {
    if (body[key] === undefined) continue;
    fields.push(`${col} = ?`);
    params.push(key === 'sort' ? Number(body[key]) || 0 : String(body[key]));
  }
  if (!fields.length) return row;
  fields.push('updated_at = ?');
  params.push(nowIso(), collectionId);
  db.prepare(`UPDATE collections SET ${fields.join(', ')} WHERE id = ?`).run(...params);
  return db.prepare('SELECT * FROM collections WHERE id = ?').get(collectionId);
}

export function archiveCollection(collectionId, familyId) {
  return db
    .prepare("UPDATE collections SET status = 'archived', updated_at = ? WHERE id = ? AND family_id = ?")
    .run(nowIso(), collectionId, familyId).changes;
}

export function addItem(collectionId, familyId, { contentId, episodeId }) {
  const col = db
    .prepare('SELECT * FROM collections WHERE id = ? AND family_id = ?')
    .get(collectionId, familyId);
  if (!col) return { error: 'COLLECTION_NOT_FOUND' };

  let resolvedContentId = contentId ? String(contentId) : null;
  if (episodeId) {
    const ep = db.prepare('SELECT * FROM episodes WHERE id = ?').get(String(episodeId));
    if (!ep) return { error: 'EPISODE_NOT_FOUND' };
    resolvedContentId = ep.content_id;
  }
  if (!resolvedContentId) return { error: 'ITEM_REQUIRED' };

  const content = db
    .prepare('SELECT * FROM contents WHERE id = ? AND family_id = ?')
    .get(resolvedContentId, familyId);
  if (!content) return { error: 'CONTENT_NOT_FOUND' };

  const exists = db
    .prepare(
      `SELECT 1 AS x FROM collection_items
       WHERE collection_id = ? AND content_id = ? AND COALESCE(episode_id, '') = ?`,
    )
    .get(collectionId, resolvedContentId, episodeId ? String(episodeId) : '');
  if (exists) return { error: 'ALREADY_IN_COLLECTION' };

  const maxSort =
    db
      .prepare('SELECT COALESCE(MAX(sort), 0) AS n FROM collection_items WHERE collection_id = ?')
      .get(collectionId).n;
  const id = uid('ci');
  db.prepare(
    `INSERT INTO collection_items (id, collection_id, content_id, episode_id, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?)`,
  ).run(id, collectionId, resolvedContentId, episodeId ? String(episodeId) : null, maxSort + 10, nowIso());
  return { id, contentId: resolvedContentId, episodeId: episodeId || null };
}

export function removeItem(collectionId, familyId, itemId) {
  const col = db
    .prepare('SELECT 1 AS x FROM collections WHERE id = ? AND family_id = ?')
    .get(collectionId, familyId);
  if (!col) return false;
  return db
    .prepare('DELETE FROM collection_items WHERE id = ? AND collection_id = ?')
    .run(itemId, collectionId).changes > 0;
}

export function reorderItems(collectionId, familyId, orderedIds) {
  const col = db
    .prepare('SELECT 1 AS x FROM collections WHERE id = ? AND family_id = ?')
    .get(collectionId, familyId);
  if (!col) return false;
  const stmt = db.prepare('UPDATE collection_items SET sort = ? WHERE id = ? AND collection_id = ?');
  orderedIds.forEach((itemId, index) => stmt.run((index + 1) * 10, String(itemId), collectionId));
  return true;
}

/** 首页/探索页用的合集摘要（带封面与数量）。 */
export function homeCollections(familyId, limit = 8) {
  const rows = db
    .prepare(
      `SELECT c.*, (SELECT COUNT(*) FROM collection_items i WHERE i.collection_id = c.id) AS item_count
       FROM collections c
       WHERE c.family_id = ? AND c.status = 'active'
       ORDER BY c.sort, c.created_at LIMIT ?`,
    )
    .all(familyId, limit);
  return rows.map((r) => serializeCollection(r));
}
