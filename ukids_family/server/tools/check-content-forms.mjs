const BASE = 'http://127.0.0.1:3000';

const login = await fetch(`${BASE}/api/auth/login`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'parent', password: 'family123' }),
});
const { token } = await login.json();

for (const form of ['series', 'film', 'audio_album', 'nursery', 'course']) {
  const r = await fetch(`${BASE}/api/contents?form=${form}&limit=1`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  const j = await r.json();
  console.log(`${form.padEnd(12)} total=${j.total}`);
}
