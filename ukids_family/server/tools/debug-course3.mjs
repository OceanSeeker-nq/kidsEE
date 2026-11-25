const BASE = 'http://127.0.0.1:3000';
const login = await fetch(`${BASE}/api/auth/login`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'parent', password: 'family123' }),
});
const d = await login.json();
const token = d.token;
const pid = d.profiles[1]?.id || d.profiles[0].id;

// 找一个已存在的课包
const { db, initializeDatabase } = await import('../src/db.js');
initializeDatabase();
const row = db.prepare("SELECT id, content_id, title FROM courses WHERE status='active' LIMIT 1").get();
if (!row) {
  console.log('no course in db');
  process.exit(0);
}
console.log('course:', row.id, row.title);

const r = await fetch(`${BASE}/api/courses/${row.id}?profileId=${pid}`, {
  headers: { Authorization: `Bearer ${token}` },
});
console.log('status:', r.status);
const body = await r.text();
console.log('body:', body.slice(0, 600));
