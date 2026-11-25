/**
 * 补齐演示内容的形态：让 film / nursery / course 都有东西可展示。
 *
 * 做法：
 *  - 挑几条单集视频标成 film（电影）
 *  - 挑几条儿歌类音频标成 nursery
 *  - 挑一条多集视频标成 course（课包）
 * 都是就地改 form，不新建内容。
 */
import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const fam = db.prepare('SELECT id FROM families LIMIT 1').get();
console.log('family:', fam.id);

/** 电影：单集视频（episodeCount = 1） */
const films = db
  .prepare(
    `SELECT c.id, c.title FROM contents c
     WHERE c.family_id = ? AND c.type = 'video' AND c.status = 'active'
       AND (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status='active') = 1
     LIMIT 3`,
  )
  .all(fam.id);
for (const f of films) {
  db.prepare("UPDATE contents SET form = 'film' WHERE id = ?").run(f.id);
  console.log('  film <-', f.title);
}

/** 儿歌：category 含 儿歌/律动 的音频 */
const nursery = db
  .prepare(
    `SELECT id, title FROM contents
     WHERE family_id = ? AND type = 'audio' AND status = 'active'
       AND (category LIKE '%儿歌%' OR category LIKE '%韵律%' OR title LIKE '%儿歌%')
     LIMIT 5`,
  )
  .all(fam.id);
for (const n of nursery) {
  db.prepare("UPDATE contents SET form = 'nursery' WHERE id = ?").run(n.id);
  console.log('  nursery <-', n.title);
}

/** 如果 still 没有 nursery，把任意 2 条音频标成儿歌 */
if (nursery.length === 0) {
  const any = db
    .prepare(
      `SELECT id, title FROM contents
       WHERE family_id = ? AND type = 'audio' AND status='active' LIMIT 2`,
    )
    .all(fam.id);
  for (const a of any) {
    db.prepare("UPDATE contents SET form = 'nursery', category = '儿歌' WHERE id = ?").run(a.id);
    console.log('  nursery(fallback) <-', a.title);
  }
}

/** 课包：挑一集数最多的视频 */
const course = db
  .prepare(
    `SELECT c.id, c.title,
       (SELECT COUNT(*) FROM episodes e WHERE e.content_id = c.id AND e.status='active') AS n
     FROM contents c
     WHERE c.family_id = ? AND c.type = 'video' AND c.status='active' AND c.form = 'series'
     ORDER BY n DESC LIMIT 1`,
  )
  .get(fam.id);
if (course && course.n >= 2) {
  db.prepare("UPDATE contents SET form = 'course' WHERE id = ?").run(course.id);
  console.log('  course <-', course.title, `(${course.n} 集)`);
}

/** 听听场景：给音频打上 audio_scene */
const scenes = ['morning', 'bedtime', 'commute', 'review'];
const audios = db
  .prepare(
    `SELECT id, title FROM contents
     WHERE family_id = ? AND type = 'audio' AND status='active' AND audio_scene = ''
     ORDER BY id`,
  )
  .all(fam.id);
audios.forEach((a, i) => {
  const scene = scenes[i % scenes.length];
  db.prepare('UPDATE contents SET audio_scene = ? WHERE id = ?').run(scene, a.id);
});
console.log('  audio_scene set for', audios.length, 'items');

console.log('\n=== form 分布 ===');
for (const row of db
  .prepare("SELECT form, COUNT(*) AS n FROM contents WHERE status='active' GROUP BY form")
  .all()) {
  console.log(`  ${row.form.padEnd(12)} ${row.n}`);
}
