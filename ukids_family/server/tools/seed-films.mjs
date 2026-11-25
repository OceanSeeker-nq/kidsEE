/**
 * 补几条「电影」：把部分视频内容拆出单集形式，标记为 film。
 *
 * 做法：复制一条内容的第 1 集，新建一条 form=film 的内容，
 * 这样电影货架有真实可播的内容。
 */
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

initializeDatabase();

const fam = db.prepare('SELECT id FROM families LIMIT 1').get();

/** 已有 film 就不重复 */
const existing = db
  .prepare("SELECT COUNT(*) AS n FROM contents WHERE family_id = ? AND form = 'film' AND status='active'")
  .get(fam.id).n;
if (existing > 0) {
  console.log('already has', existing, 'films');
  process.exit(0);
}

/** 找几条有多集的视频，各拆一部电影 */
const sources = db
  .prepare(
    `SELECT c.*, l.age_min, l.age_max FROM contents c JOIN levels l ON l.id = c.level_id
     WHERE c.family_id = ? AND c.type='video' AND c.status='active' AND c.form='series'
       AND (SELECT COUNT(*) FROM episodes e WHERE e.content_id=c.id AND e.status='active') >= 1
     ORDER BY c.level_id LIMIT 3`,
  )
  .all(fam.id);

const now = nowIso();
const insertContent = db.prepare(
  `INSERT INTO contents (id, family_id, type, title, subtitle, description, cover_url, level_id,
    content_role, age_min, age_max, language, difficulty, category, tags, status, featured,
    created_at, updated_at, form, audio_scene, season_count)
   VALUES (?, ?, 'video', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', 0, ?, ?, 'film', '', 1)`,
);
const insertEpisode = db.prepare(
  `INSERT INTO episodes (id, content_id, title, episode_no, duration_sec, media_path, media_url,
    cover_url, sort, status, created_at)
   VALUES (?, ?, ?, 1, ?, ?, NULL, ?, 1, 'active', ?)`,
);

let made = 0;
for (const src of sources) {
  const ep = db
    .prepare(
      "SELECT * FROM episodes WHERE content_id = ? AND status='active' ORDER BY sort LIMIT 1",
    )
    .get(src.id);
  if (!ep) continue;

  const id = `cnt_film_${src.id.replace(/^cnt_/, '')}`;
  const title = `${src.title} · 剧场版`;
  insertContent.run(
    id,
    fam.id,
    title,
    src.subtitle ? `${src.subtitle} Movie` : 'Movie',
    `把「${src.title}」剪成一部完整的短片，适合一次看完。`,
    src.cover_url,
    src.level_id,
    'expand',
    src.age_min,
    src.age_max,
    src.language,
    src.difficulty,
    '电影',
    '',
    now,
    now,
  );
  insertEpisode.run(
    `ep_film_${src.id.replace(/^cnt_/, '')}`,
    id,
    title,
    ep.duration_sec,
    ep.media_path,
    src.cover_url,
    now,
  );
  made++;
  console.log('  film <-', title);
}

console.log('\nmade', made, 'films');
for (const row of db
  .prepare("SELECT form, COUNT(*) AS n FROM contents WHERE status='active' GROUP BY form")
  .all()) {
  console.log(`  ${row.form.padEnd(12)} ${row.n}`);
}
