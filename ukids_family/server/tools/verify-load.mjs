const mods = ['../src/routes.js', '../src/courses.js', '../src/media_variants.js', '../src/db.js'];
for (const m of mods) {
  try {
    await import(m);
    console.log('OK  ', m);
  } catch (e) {
    console.log('FAIL', m, '->', e.message);
    process.exit(1);
  }
}
