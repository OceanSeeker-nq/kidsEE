const BASE = 'http://127.0.0.1:3000';
const login = await fetch(`${BASE}/api/auth/login`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'parent', password: 'family123' }),
});
const d = await login.json();
const token = d.token;
const pid = d.profiles[0].id;
console.log('profile:', pid);

for (const q of ['', '?limit=40', `?profileId=${pid}&limit=40`]) {
  const url = q.startsWith('?profileId') ? `${BASE}/api/words${q}` : `${BASE}/api/words?profileId=${pid}${q.replace('?', '&')}`;
  const r = await fetch(url, { headers: { Authorization: `Bearer ${token}` } });
  const j = await r.json();
  console.log(url.replace(BASE, ''), '->', r.status, 'total:', j.total, 'items:', j.items?.length);
  if (j.items?.length > 0) {
    console.log('  first:', j.items[0].text, '| level:', j.items[0].levelId);
  }
}
