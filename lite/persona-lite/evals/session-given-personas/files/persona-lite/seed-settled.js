(() => {
  const pad = (n) => String(n).padStart(2, '0');
  const ago = (days) => {
    const d = new Date();
    d.setDate(d.getDate() - days);
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  };
  const now = new Date().toISOString();
  const rows = [
    ['Fern', 'Bathroom', 7, 8],
    ['Basil', 'Kitchen', 2, 3],
    ['Cactus', 'Office', 30, 10],
    ['Spider plant', 'Living room', 7, 2],
    ['Peace lily', 'Bedroom', 7, 9],
  ];
  const plants = rows.map(([name, room, every, daysAgo]) => ({
    id: crypto.randomUUID(),
    name,
    room,
    every_days: every,
    last_watered: ago(daysAgo),
    notes: '',
    created_at: now,
    updated_at: now,
  }));
  localStorage.setItem('plant-diary.v1', JSON.stringify({ plants }));
  return 'seeded ' + plants.length;
})()
