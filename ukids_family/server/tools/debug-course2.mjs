import { db, initializeDatabase } from '../src/db.js';
import * as courses from '../src/courses.js';

initializeDatabase();

const courseId = 'course_mwtb6pay2qccqp';
const profileId = 'child_anan';

try {
  const c = courses.getCourse(courseId);
  console.log('getCourse:', c ? 'OK' : 'null');
  console.log('steps:', c?.steps?.length);
} catch (e) {
  console.log('getCourse THREW:', e.message);
  console.log(e.stack.split('\n').slice(0, 5).join('\n'));
}

try {
  const r = courses.courseForProfile(courseId, profileId);
  console.log('courseForProfile:', r ? 'OK' : 'null');
  console.log('steps:', r?.steps?.length);
  console.log('progress:', JSON.stringify(r?.progress));
} catch (e) {
  console.log('courseForProfile THREW:', e.message);
  console.log(e.stack.split('\n').slice(0, 6).join('\n'));
}
