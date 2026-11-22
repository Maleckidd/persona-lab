(() => {
  let plants;
  try {
    const data = JSON.parse(localStorage.getItem('plant-diary.v1') || '{"plants":[]}');
    plants = data.plants;
    if (!Array.isArray(plants)) throw new Error('no plants list');
  } catch (e) {
    return "# Plants stored in the app\n\n(the app's storage could not be read: " + String((e && e.message) || e).split('\n')[0] + ')';
  }
  const t = new Date();
  const today = Date.UTC(t.getFullYear(), t.getMonth(), t.getDate()) / 86400000;
  const rel = (iso) => {
    const p = String(iso).split('-');
    const n = Math.round(Date.UTC(+p[0], +p[1] - 1, +p[2]) / 86400000 - today);
    if (n === 0) return 'today';
    if (n === -1) return 'yesterday';
    if (n === 1) return 'tomorrow';
    return n < 0 ? -n + ' days ago' : 'in ' + n + ' days';
  };
  const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
  const sorted = plants.slice().sort(
    (a, b) =>
      cmp(String(a.name).toLowerCase(), String(b.name).toLowerCase()) ||
      cmp(String(a.last_watered), String(b.last_watered)) ||
      cmp(String(a.created_at), String(b.created_at)),
  );
  const names = sorted.map((p) => p.name).join(', ') || 'none';
  const lines = sorted.map((p) => {
    const notes = String(p.notes || '').replace(/\s*[\r\n]+\s*/g, ' ').trim() || 'none';
    return `- ${p.name} — room: ${p.room} — water every ${p.every_days} ${p.every_days === 1 ? 'day' : 'days'} — last watered ${p.last_watered} (${rel(p.last_watered)}) — notes: ${notes}`;
  });
  return '# Plants stored in the app\n\nPlants in the app (by name): ' + names + (lines.length ? '\n\n' + lines.join('\n') : '');
})()
