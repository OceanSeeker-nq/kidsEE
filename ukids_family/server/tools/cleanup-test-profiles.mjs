import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const keep = ['child_duoduo', 'child_anan'];
const all = db.prepare('SELECT id, name, archived FROM profiles').all();
console.log('profiles:', all.map((p) => `${p.id}(${p.name})`).join(', '));

for (const p of all) {
  if (!keep.includes(p.id)) {
    db.prepare('DELETE FROM profiles WHERE id = ?').run(p.id);
    console.log('  removed', p.id, p.name);
  }
}

const remain = db.prepare('SELECT id, name FROM profiles').all();
console.log('remaining:', remain.map((p) => `${p.id}(${p.name})`).join(', '));

// 统计残留
for (const t of ['courses', 'course_steps', 'course_progress', 'episode_media', 'collections']) {
  const n = db.prepare(`SELECT COUNT(*) AS n FROM ${t}`).get().n;
  console.log(`  ${t}: ${n}`);
}
