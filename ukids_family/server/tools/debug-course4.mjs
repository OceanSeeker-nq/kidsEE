import { db, initializeDatabase } from '../src/db.js';
import * as courses from '../src/courses.js';
import * as learning from '../src/learning.js';

initializeDatabase();

const row = db.prepare("SELECT id FROM courses WHERE status='active' LIMIT 1").get();
const profile = learning.getProfile('child_anan', 'fam_family');

console.log('courseId:', row?.id);
console.log('profile:', profile?.id, profile?.family_id);

try {
  const c = courses.courseForProfile(row.id, profile.id);
  console.log('OK', JSON.stringify({ steps: c.steps.length, progress: c.progress }));
} catch (e) {
  console.log('THREW:', e.message);
  console.log(e.stack.split('\n').slice(0, 8).join('\n'));
}
