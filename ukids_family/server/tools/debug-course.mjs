const BASE = 'http://127.0.0.1:3000';
const login = await fetch(`${BASE}/api/auth/login`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'parent', password: 'family123' }),
});
const d = await login.json();
const token = d.token;
const pid = d.profiles[1]?.id || d.profiles[0].id;

const pin = await fetch(`${BASE}/api/auth/parent-pin`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
  body: JSON.stringify({ pin: '1234' }),
});
const pinData = await pin.json();
const pt = pinData.parentToken || pinData.token;

const list = await fetch(`${BASE}/api/contents?profileId=${pid}&type=video&limit=5`, {
  headers: { Authorization: `Bearer ${token}` },
});
const lj = await list.json();
const cid = lj.items[0].id;
console.log('content:', cid);

const created = await fetch(`${BASE}/api/admin/contents/${cid}/courses`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}`, 'X-Parent-Token': pt },
  body: JSON.stringify({ title: 'debug course' }),
});
const cj = await created.json();
console.log('course created:', created.status, cj.id);

const got = await fetch(`${BASE}/api/courses/${cj.id}?profileId=${pid}`, {
  headers: { Authorization: `Bearer ${token}` },
});
console.log('GET course status:', got.status);
const gj = await got.json();
console.log('body:', JSON.stringify(gj).slice(0, 400));
