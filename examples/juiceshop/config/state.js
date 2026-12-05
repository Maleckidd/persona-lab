// capture_state for Juice Shop: what the shop holds for the person, read live
// from the open page (a cold reload would drop the guest basket, which lives in
// sessionStorage) and from the shop's API with the page's own sign-in token.
// Evaluated in the page; returns a Markdown string.
(async () => {
  const out = [];
  const money = (n) => (typeof n === 'number' ? n.toFixed(2) : String(n));
  const token = localStorage.getItem('token');
  let email = null;
  if (token) {
    try {
      const p = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
      email = (p.data && p.data.email) || null;
    } catch (e) { /* unreadable token: treated as signed out below */ }
  }
  out.push(email ? `Signed in as: ${email}` : 'Signed in: no (guest)');

  const api = async (path) => {
    const r = await fetch(path, { headers: { Authorization: `Bearer ${token}` } });
    if (!r.ok) throw new Error(`${path}: HTTP ${r.status}`);
    return (await r.json()).data;
  };

  // The guest basket: product ids and quantities only, so name them from the catalogue.
  let guest = [];
  try { guest = JSON.parse(sessionStorage.getItem('guestBasket') || '[]') || []; } catch (e) { guest = []; }
  if (Array.isArray(guest) && guest.length) {
    let names = {};
    try { (await (await fetch('/api/Products')).json()).data.forEach((p) => { names[p.id] = p.name; }); } catch (e) { names = {}; }
    out.push('', '## Guest basket (not signed in)');
    guest.forEach((i) => out.push(`- ${names[i.ProductId] || `product ${i.ProductId}`} × ${i.quantity}`));
  }

  if (!email) {
    if (!guest.length) out.push('', '## Basket', 'empty');
    return out.join('\n');
  }

  const sections = [
    ['Basket', async () => {
      const bid = sessionStorage.getItem('bid');
      if (!bid) return ['(no basket id in this session)'];
      const b = await api(`/rest/basket/${bid}`);
      const items = (b.Products || []).map((p) => `- ${p.name} × ${p.BasketItem.quantity} (${money(p.price)} each)`);
      return items.length ? items : ['empty'];
    }],
    ['Saved addresses', async () => {
      const a = await api('/api/Addresss');
      return a.length ? a.map((x) => `- ${x.fullName}, ${x.streetAddress}, ${x.zipCode} ${x.city}, ${x.state || ''} ${x.country}, phone ${x.mobileNum}`) : ['none'];
    }],
    ['Saved payment cards', async () => {
      const c = await api('/api/Cards');
      return c.length ? c.map((x) => `- ${x.fullName}, card ${x.cardNum}, expires ${x.expMonth}/${x.expYear}`) : ['none'];
    }],
    ['Orders placed', async () => {
      const o = await api('/rest/order-history');
      return o.length
        ? o.map((x) => `- order ${x.orderId}: ${(x.products || []).map((p) => `${p.name} × ${p.quantity}`).join(', ')}; total ${money(x.totalPrice)}`)
        : ['none'];
    }],
  ];
  for (const [title, read] of sections) {
    out.push('', `## ${title}`);
    try { out.push(...(await read())); } catch (e) { out.push(`(could not read: ${e.message})`); }
  }
  return out.join('\n');
})()
