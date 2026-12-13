(function () {
  'use strict';

  var KEY = 'plant-diary.v1';
  var ROOMS = ['Living room', 'Bedroom', 'Kitchen', 'Bathroom', 'Office', 'Balcony', 'Other'];
  var INTERVALS = [1, 2, 3, 7, 14, 30];
  var view = document.getElementById('view');
  var toastEl = document.getElementById('toast');
  var toastTimer = null;

  // --- storage ---------------------------------------------------------------

  function load() {
    try {
      var data = JSON.parse(localStorage.getItem(KEY) || '{"plants":[]}');
      return data && Array.isArray(data.plants) ? data : { plants: [] };
    } catch (e) {
      return { plants: [] };
    }
  }

  function save(data) {
    localStorage.setItem(KEY, JSON.stringify(data));
  }

  function newId() {
    if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
    return 'p-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 10);
  }

  function findPlant(data, id) {
    for (var i = 0; i < data.plants.length; i++) if (data.plants[i].id === id) return data.plants[i];
    return null;
  }

  // --- dates (local; day differences go through UTC so DST cannot shift them) ---

  function pad(n) {
    return (n < 10 ? '0' : '') + n;
  }

  function isoToday() {
    var d = new Date();
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
  }

  function dayNumber(iso) {
    var p = iso.split('-');
    return Math.round(Date.UTC(+p[0], +p[1] - 1, +p[2]) / 86400000);
  }

  function daysUntilNext(plant) {
    return dayNumber(plant.last_watered) + plant.every_days - dayNumber(isoToday());
  }

  function plural(n, one, many) {
    return n + ' ' + (n === 1 ? one : many);
  }

  function statusText(plant) {
    var left = daysUntilNext(plant);
    if (left < 0) return 'Overdue by ' + plural(-left, 'day', 'days');
    if (left === 0) return 'Water today';
    return 'Next in ' + plural(left, 'day', 'days');
  }

  function nextDate(plant) {
    var d = new Date(dayNumber(plant.last_watered) * 86400000 + plant.every_days * 86400000);
    return d.getUTCFullYear() + '-' + pad(d.getUTCMonth() + 1) + '-' + pad(d.getUTCDate());
  }

  // --- small DOM helpers ---------------------------------------------------------

  function el(tag, attrs, text) {
    var e = document.createElement(tag);
    if (attrs) for (var k in attrs) e.setAttribute(k, attrs[k]);
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function button(text, cls, onclick) {
    var b = el('button', { type: 'button', 'class': cls || '' }, text);
    b.addEventListener('click', onclick);
    return b;
  }

  function toast(text) {
    toastEl.textContent = text;
    toastEl.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      toastEl.hidden = true;
    }, 2500);
  }

  function go(hash) {
    if (location.hash === hash) render();
    else location.hash = hash;
  }

  function dropIcon() {
    var ns = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    var path = document.createElementNS(ns, 'path');
    path.setAttribute('d', 'M12 2.5C9 6.8 5.5 10.4 5.5 14.5a6.5 6.5 0 0 0 13 0C18.5 10.4 15 6.8 12 2.5z');
    svg.appendChild(path);
    return svg;
  }

  // --- the list ------------------------------------------------------------------

  function waterPlant(id) {
    var data = load();
    var p = findPlant(data, id);
    if (!p) return;
    p.last_watered = isoToday();
    p.updated_at = new Date().toISOString();
    save(data);
    render();
  }

  function waterAll() {
    var data = load();
    var today = isoToday();
    var now = new Date().toISOString();
    data.plants.forEach(function (p) {
      p.last_watered = today;
      p.updated_at = now;
    });
    save(data);
    render();
    toast('All caught up!');
  }

  function renderList() {
    var data = load();
    view.textContent = '';
    if (data.plants.length === 0) {
      var empty = el('div', { 'class': 'empty' });
      empty.appendChild(el('p', null, 'No plants yet. Add your first plant.'));
      empty.appendChild(addButton());
      view.appendChild(empty);
      return;
    }
    var actions = el('div', { 'class': 'actions' });
    actions.appendChild(button('Watered today', 'primary', waterAll));
    actions.appendChild(addButton());
    view.appendChild(actions);

    var sorted = data.plants.slice().sort(function (a, b) {
      return daysUntilNext(a) - daysUntilNext(b) || a.name.localeCompare(b.name);
    });
    sorted.forEach(function (p) {
      var card = el('div', { 'class': 'card' });
      var body = el('a', { 'class': 'card-body', href: '#/plant/' + p.id });
      body.style.color = 'inherit';
      body.style.textDecoration = 'none';
      body.appendChild(el('strong', null, p.name));
      body.appendChild(el('span', { 'class': 'muted' }, p.room));
      body.appendChild(el('div', { 'class': 'status' + (daysUntilNext(p) < 0 ? ' overdue' : '') }, statusText(p)));
      card.appendChild(body);
      var drop = el('button', { type: 'button', 'class': 'drop', 'aria-label': 'Mark as watered' });
      drop.appendChild(dropIcon());
      drop.addEventListener('click', function () {
        waterPlant(p.id);
      });
      card.appendChild(drop);
      view.appendChild(card);
    });
  }

  function addButton() {
    var a = el('a', { 'class': 'button', href: '#/add' }, '+ Add plant');
    return a;
  }

  // --- add / edit --------------------------------------------------------------------

  function field(id, labelText, control) {
    var wrap = el('div');
    wrap.appendChild(el('label', { 'for': id }, labelText));
    wrap.appendChild(control);
    return wrap;
  }

  function renderForm(existing) {
    view.textContent = '';
    view.appendChild(el('h2', null, existing ? 'Edit plant' : 'Add plant'));
    var form = el('form', { novalidate: '' });

    var name = el('input', { id: 'f-name', type: 'text', autocomplete: 'off' });
    name.value = existing ? existing.name : '';
    var nameErr = el('p', { 'class': 'error' });
    nameErr.hidden = true;
    var nameWrap = field('f-name', 'Name', name);
    nameWrap.appendChild(nameErr);
    form.appendChild(nameWrap);

    var room = el('select', { id: 'f-room' });
    ROOMS.forEach(function (r) {
      room.appendChild(el('option', { value: r }, r));
    });
    room.value = existing ? existing.room : ROOMS[0];
    form.appendChild(field('f-room', 'Room', room));

    var every = el('select', { id: 'f-every' });
    var ph = el('option', { value: '', disabled: '' }, 'Select');
    every.appendChild(ph);
    INTERVALS.forEach(function (n) {
      every.appendChild(el('option', { value: String(n) }, String(n)));
    });
    every.value = existing ? String(existing.every_days) : '';
    if (!existing) ph.selected = true;
    var everyErr = el('p', { 'class': 'error' });
    everyErr.hidden = true;
    var everyWrap = field('f-every', 'Interval', every);
    everyWrap.appendChild(everyErr);
    form.appendChild(everyWrap);

    var last = el('input', { id: 'f-last', type: 'date' });
    last.value = existing ? existing.last_watered : isoToday();
    form.appendChild(field('f-last', 'Last watered', last));

    var notes = el('textarea', { id: 'f-notes', rows: '3' });
    notes.value = existing ? existing.notes : '';
    form.appendChild(field('f-notes', 'Notes (optional)', notes));

    var actions = el('div', { 'class': 'actions' });
    actions.appendChild(el('button', { type: 'submit', 'class': 'primary' }, 'Save plant'));
    actions.appendChild(el('a', { 'class': 'button', href: existing ? '#/plant/' + existing.id : '#/' }, 'Cancel'));
    form.appendChild(actions);

    form.addEventListener('submit', function (ev) {
      ev.preventDefault();
      var nm = name.value.trim();
      var iv = parseInt(every.value, 10);
      nameErr.hidden = nm !== '';
      nameErr.textContent = nm ? '' : 'Enter a name.';
      everyErr.hidden = iv > 0;
      everyErr.textContent = iv > 0 ? '' : 'Pick an interval.';
      if (!nm || !(iv > 0)) return;
      var data = load();
      var now = new Date().toISOString();
      var p = existing ? findPlant(data, existing.id) : null;
      if (p) {
        p.name = nm;
        p.room = room.value;
        p.every_days = iv;
        p.last_watered = last.value || isoToday();
        p.notes = notes.value.trim();
        p.updated_at = now;
        save(data);
        go('#/plant/' + p.id);
      } else {
        data.plants.push({
          id: newId(),
          name: nm,
          room: room.value,
          every_days: iv,
          last_watered: last.value || isoToday(),
          notes: notes.value.trim(),
          created_at: now,
          updated_at: now
        });
        save(data);
        go('#/');
      }
    });
    view.appendChild(form);
  }

  // --- a plant ------------------------------------------------------------------------

  function renderDetail(id) {
    var data = load();
    var p = findPlant(data, id);
    view.textContent = '';
    if (!p) {
      view.appendChild(el('p', null, 'This plant is not in your diary.'));
      view.appendChild(el('a', { 'class': 'button', href: '#/' }, 'Back to my plants'));
      return;
    }
    view.appendChild(el('h2', null, p.name));
    var dl = el('dl');
    function row(label, value) {
      dl.appendChild(el('dt', null, label));
      dl.appendChild(el('dd', null, value));
    }
    row('Room', p.room);
    row('Water', 'Every ' + plural(p.every_days, 'day', 'days'));
    row('Last watered', p.last_watered);
    row('Next watering', nextDate(p) + ' (' + statusText(p) + ')');
    row('Notes', p.notes || 'none');
    view.appendChild(dl);

    var actions = el('div', { 'class': 'actions' });
    actions.appendChild(el('a', { 'class': 'button', href: '#/plant/' + p.id + '/edit' }, 'Edit'));
    actions.appendChild(
      button('Delete plant', 'danger', function () {
        if (!confirm('Delete ' + p.name + '? This cannot be undone.')) return;
        var d = load();
        d.plants = d.plants.filter(function (x) {
          return x.id !== p.id;
        });
        save(d);
        go('#/');
      })
    );
    view.appendChild(actions);
    view.appendChild(el('a', { href: '#/' }, 'Back to my plants'));
  }

  // --- routing ------------------------------------------------------------------------

  function render() {
    var parts = (location.hash || '#/').replace(/^#\/?/, '').split('/');
    document.getElementById('today').textContent = new Date().toLocaleDateString('en-GB', {
      weekday: 'long',
      day: 'numeric',
      month: 'long'
    });
    if (parts[0] === 'add') renderForm(null);
    else if (parts[0] === 'plant' && parts[1] && parts[2] === 'edit') {
      var p = findPlant(load(), parts[1]);
      if (p) renderForm(p);
      else renderDetail(parts[1]);
    } else if (parts[0] === 'plant' && parts[1]) renderDetail(parts[1]);
    else renderList();
    window.scrollTo(0, 0);
  }

  window.addEventListener('hashchange', render);
  render();
})();
