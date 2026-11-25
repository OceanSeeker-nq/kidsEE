import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

for (const t of ['episode_media', 'courses', 'course_steps', 'course_progress']) {
  const cols = db.prepare(`PRAGMA table_info(${t})`).all();
  console.log(`${t}: ${cols.length ? cols.map((c) => c.name).join(',') : 'MISSING'}`);
}

const idx = db
  .prepare("SELECT name FROM sqlite_master WHERE type='index' AND (name LIKE 'ix_episode_media%' OR name LIKE 'ix_course%')")
  .all();
console.log('indexes:', idx.map((r) => r.name).join(','));
