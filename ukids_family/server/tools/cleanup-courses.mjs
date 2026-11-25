import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const cs = db.prepare('SELECT id, title FROM courses').all();
console.log('courses before:', cs.length);
for (const c of cs) console.log('  ', c.id, c.title);

db.prepare('DELETE FROM course_progress').run();
db.prepare('DELETE FROM course_steps').run();
db.prepare('DELETE FROM courses').run();
console.log('courses cleared');

for (const t of ['courses', 'course_steps', 'course_progress', 'episode_media']) {
  console.log(`  ${t}: ${db.prepare(`SELECT COUNT(*) AS n FROM ${t}`).get().n}`);
}
