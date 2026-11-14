/* What every concept stands on: the sample's lookups, what is placed where, the canvas, the inspector, placing and steering.
   A concept decides how the feed, the chains and the layers sit together, and draws that over this. */
const FC = (() => {
  'use strict';
  const NS = 'http://www.w3.org/2000/svg';
  const el = (tag, attrs, ...kids) => {
    const e = document.createElement(tag);
    if (attrs) for (const k in attrs) {
      const v = attrs[k];
      if (v == null || v === false) continue;
      if (k === 'class') e.className = v;
      else if (k === 'html') e.innerHTML = v;
      else if (k === 'style') e.style.cssText = v;
      else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
      else e.setAttribute(k, v === true ? '' : v);
    }
    for (const c of kids.flat(3)) if (c != null && c !== false) e.append(c);
    return e;
  };
  const sv = (tag, attrs = {}, parent) => {
    const e = document.createElementNS(NS, tag);
    for (const k in attrs) if (attrs[k] != null) e.setAttribute(k, attrs[k]);
    if (parent) parent.append(e);
    return e;
  };
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const phone = matchMedia('(max-width:699px)');
  const fine = matchMedia('(hover:hover) and (pointer:fine)');

  /* Kind and stance are never colour alone: a square, a triangle and a broken ring; a disc with a plus, a broken ring with a minus, an open diamond. */
  const G = {
    fact: '<rect x="3" y="3" width="8" height="8" rx="1.6" fill="currentColor"/>',
    signal: '<path d="M7 2.9 11.4 10.7H2.6z" fill="currentColor" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/>',
    hype: '<circle cx="7" cy="7" r="4.2" fill="none" stroke="currentColor" stroke-width="1.7" stroke-dasharray="2.3 2.1"/>',
    point: '<circle cx="7" cy="7" r="2.4" fill="currentColor"/>',
    chain: [2.5, 7, 11.5].map(y => [2.5, 7, 11.5].map(x => `<circle cx="${x}" cy="${y}" r="1.35" fill="currentColor"/>`).join('')).join(''),
    supports: '<circle cx="7" cy="7" r="5.6" fill="currentColor"/><path d="M7 4.2v5.6M4.2 7h5.6" stroke="var(--surface)" stroke-width="1.5" stroke-linecap="round"/>',
    disputes: '<circle cx="7" cy="7" r="4.9" fill="none" stroke="currentColor" stroke-width="1.5" stroke-dasharray="2.7 2.1"/><path d="M4.7 7h4.6" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>',
    neither: '<path d="M7 2 12 7 7 12 2 7z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/>',
    x: '<path d="M3.5 3.5l7 7M10.5 3.5l-7 7" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>',
    left: '<path d="M8.8 3 4.8 7l4 4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>',
    right: '<path d="M5.2 3l4 4-4 4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>',
    minus: '<path d="M3 7h8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>',
    plus: '<path d="M3 7h8M7 3v8" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>',
    up: '<path d="M3 9l4-4 4 4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>'
  };
  const glyph = (name, cls = '') => `<svg class="gl ${cls}" viewBox="0 0 14 14" aria-hidden="true">${G[name]}</svg>`;
  const STANCE = {supports: 'Supports', disputes: 'Disputes', neither: 'Neither'};
  const GROUPS = [['supports', 'Supporting'], ['disputes', 'Disputing'], ['neither', 'Other']];

  const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const MLONG = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  const WD = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'], WDL = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  const date = on => new Date(on + 'T00:00:00Z');
  const fmt = {
    day: on => date(on).getUTCDate() + ' ' + MONTHS[date(on).getUTCMonth()],
    wd: on => WD[date(on).getUTCDay()],
    long: on => `${WDL[date(on).getUTCDay()]} ${date(on).getUTCDate()} ${MLONG[date(on).getUTCMonth()]}`
  };

  const CH = {}, LY = {}, IT = {}, DAYBY = {};
  CHAINS.forEach(c => CH[c.id] = c); LAYERS.forEach(l => LY[l.id] = l); ITEMS.forEach(i => IT[i.id] = i); DAYS.forEach(d => DAYBY[d.on] = d);
  const WEEK = new Set(DAYS.map(d => d.on));
  const hueStyle = c => `--h:${c.hue}` + (c.grey ? ';--cm:.1' : '');
  const itemsOf = on => ITEMS.filter(i => i.on === on);

  /* ---- what is placed where ---- */
  const key = (it, cid) => it.id + '@' + cid;
  const placed = new Map(), skipped = new Set(), subs = [], log = [];
  const rules = {fact: true, signal: true, hype: false};
  const agent = {here: true};
  ITEMS.forEach(it => it.fits.forEach(f => { if (f.by) placed.set(key(it, f.chain), f.by); }));
  const emit = ev => subs.slice().forEach(fn => fn(ev));
  const lastSpine = (cid, on) => {
    const sp = nodesOf(cid, false).filter(n => n.spine && n.on <= on);
    return sp.length ? sp[sp.length - 1].id : CH[cid].nodes[0].id;
  };
  const Store = {
    on: fn => subs.push(fn), rules, agent, emit,
    stateOf: (it, f) => placed.has(key(it, f.chain)) ? 'placed' : skipped.has(key(it, f.chain)) ? 'skipped' : 'held',
    who: (it, f) => placed.get(key(it, f.chain)),
    itemState(it) { const s = it.fits.map(f => Store.stateOf(it, f)); return s.includes('placed') ? 'placed' : s.includes('held') ? 'held' : 'loose'; },
    place(it, cid, by = 'you', to) {
      let f = it.fits.find(f => f.chain === cid);
      if (!f) { f = {chain: cid, rel: 'related', to: to || lastSpine(cid, it.on), mine: true}; it.fits.push(f); }
      if (placed.has(key(it, cid))) return;
      skipped.delete(key(it, cid)); placed.set(key(it, cid), by);
      log.unshift({now: true, by, text: `${it.title} on ${CH[cid].title}`});
      emit({type: 'place', item: it, fit: f, by});
    },
    remove(it, cid) {
      const f = it.fits.find(f => f.chain === cid);
      if (!f || !placed.delete(key(it, cid))) return;
      if (f.mine) it.fits.splice(it.fits.indexOf(f), 1);
      emit({type: 'remove', item: it, fit: f});
    },
    skip(it, cid) { skipped.add(key(it, cid)); emit({type: 'skip', item: it, fit: it.fits.find(f => f.chain === cid)}); },
    counts() {
      const c = {placed: 0, held: 0, loose: 0};
      ITEMS.forEach(it => c[Store.itemState(it)]++);
      return c;
    },
    /* Steering: letting a kind be placed without asking places what the agent was holding of that kind, one after another. */
    setRule(kind, alone) {
      rules[kind] = alone; emit({type: 'rule'});
      if (!alone) return;
      const todo = ITEMS.flatMap(it => it.kind === kind ? it.fits.filter(f => Store.stateOf(it, f) === 'held').map(f => [it, f]) : []);
      todo.forEach(([it, f], i) => setTimeout(() => Store.place(it, f.chain, 'agent'), reduce.matches ? 0 : 140 * i));
    },
    setAgent(here) { agent.here = here; emit({type: 'agent'}); }
  };
  ITEMS.slice().reverse().forEach(it => it.fits.forEach(f => {
    log.push({when: `${fmt.wd(it.on)} ${it.at}`, by: 'agent', held: !f.by, text: `${it.title} ${f.by ? 'on' : 'for'} ${CH[f.chain].title}`});
  }));

  const onChain = (cid, held) => ITEMS.flatMap(it => it.fits.filter(f => f.chain === cid).map(f => ({it, f, st: Store.stateOf(it, f)})))
    .filter(x => x.st === 'placed' || (held && x.st === 'held'));
  /* A chain as it stands now: its own nodes, the items placed on it, and (if asked) the ones held for it. */
  function nodesOf(cid, held = true) {
    return [...CH[cid].nodes, ...onChain(cid, held).map(({it, f, st}) =>
      ({id: it.id, item: it, fit: f, kind: it.kind, on: it.on, at: it.at, label: it.title, source: it.source, spine: f.rel === 'led_to' && st === 'placed', held: st === 'held'}))];
  }
  function linksOf(cid, held = true) {
    const ids = new Set(nodesOf(cid, held).map(n => n.id));
    return [...CH[cid].links, ...onChain(cid, held).map(({it, f, st}) =>
      f.rel === 'led_to' ? {from: f.to, to: it.id, rel: f.rel, held: st === 'held'} : {from: it.id, to: f.to, rel: f.rel, held: st === 'held'})]
      .filter(l => ids.has(l.from) && ids.has(l.to));
  }
  const labelOf = (cid, id) => {
    const n = (CH[cid] ? CH[cid].nodes : LY[cid].nodes).find(n => n.id === id);
    return n ? n.label : IT[id] ? IT[id].title : '';
  };
  /* Weight is only this: which attached chains bear on a node, and which way each leans. */
  const bearing = (cid, nid, on) => LAYERS.filter(l => l.target === cid && (!on || on.has(l.id)) && l.touches.some(t => t.node === nid));
  const attached = cid => LAYERS.filter(l => l.target === cid);
  const bearBadge = (cid, nid, on) => {
    const b = bearing(cid, nid, on), out = [];
    for (const [s] of GROUPS) { const n = b.filter(l => l.stance === s).length; if (n) out.push(`<span class="bear" title="${n} ${STANCE[s].toLowerCase()}">${glyph(s)}${n}</span>`); }
    return out.join('');
  };

  /* ---- time down the page: every date is a plane; a day of this week gives each kept item a row of its own ---- */
  function layout(entries, o) {
    o = Object.assign({pitchOld: 38, pitchWeek: 60, head: 44, gapOld: 12, gapWeek: 18, top: 0, days: true}, o);
    const byDay = new Map();
    entries.forEach(e => { if (!byDay.has(e.on)) byDay.set(e.on, []); byDay.get(e.on).push(e); });
    if (o.days) DAYS.forEach(d => byDay.has(d.on) || byDay.set(d.on, []));
    const y = new Map(), planes = [];
    let top = o.top;
    [...byDay.keys()].sort().forEach(on => {
      const es = byDay.get(on), week = WEEK.has(on), pitch = !week ? o.pitchOld : on === o.open ? o.pitchOpen : o.pitchWeek, head = week ? o.head : 0;
      es.sort((a, b) => (a.at || '').localeCompare(b.at || ''));
      let rows = 0; const colRows = {};
      es.forEach(e => {
        if (week || o.solo) e.row = rows++;
        else { e.row = colRows[e.col] = (colRows[e.col] == null ? 0 : colRows[e.col] + 1); rows = Math.max(rows, e.row + 1); }
        y.set(e.key, top + head + e.row * pitch + pitch / 2);
      });
      const h = head + Math.max(1, rows) * pitch;
      planes.push({on, top, h, week, head, mid: top + head + pitch / 2});
      top += h + (week ? o.gapWeek : o.gapOld);
    });
    return {y, planes, height: top, plane: on => planes.find(p => p.on === on)};
  }

  /* ---- pan by drag, zoom by wheel and pinch ---- */
  function panzoom(stage, world, o = {}) {
    const v = {x: 0, y: 0, k: 1}, min = o.min || .25, max = o.max || 2.5, ptrs = new Map();
    let moved = false, grab = null, gap = 0, mid = null;
    const apply = () => { world.style.transform = `translate(${v.x}px,${v.y}px) scale(${v.k})`; if (o.onView) o.onView(v); };
    const still = () => world.classList.remove('glide');
    const zoomAt = (px, py, k) => { k = clamp(k, min, max); v.x = px - (px - v.x) * k / v.k; v.y = py - (py - v.y) * k / v.k; v.k = k; apply(); };
    const local = e => { const r = stage.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
    const two = () => { const [a, b] = [...ptrs.values()]; return {m: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], d: Math.hypot(a[0] - b[0], a[1] - b[1]) || 1}; };
    stage.addEventListener('pointerdown', e => {
      if (e.button || e.target.closest('[data-drag]')) return;
      still(); ptrs.set(e.pointerId, local(e));
      if (ptrs.size === 1) { grab = {p: local(e), x: v.x, y: v.y}; moved = false; }
      else if (ptrs.size === 2) { const t = two(); gap = t.d; mid = t.m; moved = true; }
    });
    addEventListener('pointermove', e => {
      if (!ptrs.has(e.pointerId)) return;
      const p = local(e);
      ptrs.set(e.pointerId, p);
      if (ptrs.size === 1 && grab) {
        const dx = p[0] - grab.p[0], dy = p[1] - grab.p[1];
        if (!moved && Math.hypot(dx, dy) < 5) return;
        if (!moved) { moved = true; stage.classList.add('dragging'); if (o.onDrag) o.onDrag(); }
        v.x = grab.x + dx; v.y = grab.y + dy; apply();
      } else if (ptrs.size === 2) {
        const t = two();
        v.x += t.m[0] - mid[0]; v.y += t.m[1] - mid[1]; mid = t.m;
        zoomAt(t.m[0], t.m[1], v.k * t.d / gap); gap = t.d;
      }
    });
    const lift = e => {
      if (!ptrs.delete(e.pointerId)) return;
      if (ptrs.size === 1) grab = {p: [...ptrs.values()][0], x: v.x, y: v.y};
      if (!ptrs.size) { stage.classList.remove('dragging'); grab = null; }
    };
    addEventListener('pointerup', lift); addEventListener('pointercancel', lift);
    stage.addEventListener('click', e => { if (moved) { e.stopPropagation(); e.preventDefault(); moved = false; } }, true);
    stage.addEventListener('wheel', e => { e.preventDefault(); still(); const [px, py] = local(e); zoomAt(px, py, v.k * Math.exp(-e.deltaY * (e.ctrlKey ? .012 : .0018))); }, {passive: false});
    let g0 = 1;
    stage.addEventListener('gesturestart', e => { e.preventDefault(); g0 = v.k; });
    stage.addEventListener('gesturechange', e => { e.preventDefault(); const [px, py] = local(e); zoomAt(px, py, g0 * e.scale); });
    const to = (nv, glide = true) => { world.classList.toggle('glide', glide && !reduce.matches); Object.assign(v, nv); apply(); };
    /* show a rectangle of the world inside the stage, leaving room for whatever lies over its edges */
    const fit = (r, glide = true, f = {}) => {
      const pad = Object.assign({t: 20, r: 20, b: 20, l: 20}, f.pad), W = stage.clientWidth - pad.l - pad.r, H = stage.clientHeight - pad.t - pad.b;
      const k = clamp(Math.min(W / r.w, f.width ? Infinity : H / r.h), min, f.maxK || 1);
      to({k, x: pad.l + (W - r.w * k) / 2 - r.x * k, y: f.width ? pad.t - r.y * k : pad.t + (H - r.h * k) / 2 - r.y * k}, glide);
    };
    const nudge = f => { world.classList.toggle('glide', !reduce.matches); zoomAt(stage.clientWidth / 2, stage.clientHeight / 2, v.k * f); };
    return {v, to, fit, zoomAt, nudge, apply, still};
  }

  /* ---- inspector: a card beside what was pressed; a sheet on a phone ---- */
  const pop = el('div', {class: 'pop card', role: 'dialog', 'aria-label': 'Details'});
  let popNow = null;
  const Pop = {
    el: pop,
    open(anchor, build, mark) {
      if (popNow && popNow.mark) popNow.mark(false);
      popNow = {anchor, build, mark};
      if (mark) mark(true);
      pop.replaceChildren(build());
      pop.scrollTop = 0;
      Pop.place();
      pop.classList.add('show');
    },
    place() {
      if (!popNow || phone.matches) { pop.style.left = pop.style.top = ''; return; }
      const a = popNow.anchor, r = a && a.isConnected ? a.getBoundingClientRect() : null, w = 320, h = pop.offsetHeight;
      if (!r) return;
      let x = r.right + 12;
      if (x + w > innerWidth - 12) x = r.left - 12 - w;
      if (x < 12) x = clamp(r.left, 12, innerWidth - w - 12);
      const below = x < r.right && x + w > r.left;
      pop.style.left = x + 'px';
      pop.style.top = clamp(below ? r.bottom + 10 : r.top - 14, 72, Math.max(72, innerHeight - h - 16)) + 'px';
      pop.style.transformOrigin = (x > r.left ? 'left ' : 'right ') + 'top';
    },
    refresh() { if (popNow) { const s = pop.scrollTop; pop.replaceChildren(popNow.build()); pop.scrollTop = s; Pop.place(); } },
    close() { if (!popNow) return; if (popNow.mark) popNow.mark(false); popNow = null; pop.classList.remove('show'); }
  };
  addEventListener('keydown', e => { if (e.key === 'Escape') Pop.close(); });
  document.addEventListener('pointerdown', e => { if (popNow && !pop.contains(e.target) && !e.target.closest('[data-pop]')) Pop.close(); }, true);
  const xBtn = () => el('button', {class: 'xb', 'aria-label': 'Close', html: glyph('x'), onclick: Pop.close});
  const btn = (label, fn, cls = '', style) => el('button', {class: 'btn ' + cls, style, onclick: e => { e.stopPropagation(); fn(e); }}, label);
  const kindTag = (kind, c) => el('span', {class: 'tagk' + (c ? ' hue' : ''), style: c ? hueStyle(c) : null, html: glyph(kind)}, KINDS[kind]);

  const fitRow = (it, f) => {
    const c = CH[f.chain], st = Store.stateOf(it, f), target = labelOf(f.chain, f.to);
    const phrase = f.rel === 'led_to' ? `Led on from ${target}` : `${RELS[f.rel]} ${target}`;
    const state = st === 'placed' ? (Store.who(it, f) === 'you' ? 'Placed by you' : 'Placed by agent') : st === 'held' ? 'Held for you' : 'Skipped';
    return el('div', {class: 'row hue', style: hueStyle(c)},
      el('span', {class: 'g', html: glyph('chain')}),
      el('span', {class: 'tx'}, el('b', {}, c.title), el('i', {class: 'wrap'}, phrase), el('i', {}, state)),
      el('span', {class: 'acts'}, st === 'placed' ? btn('Remove', () => Store.remove(it, f.chain), 'quiet')
        : [btn('Place', () => Store.place(it, f.chain), 'hue go'), st === 'held' && btn('Skip', () => Store.skip(it, f.chain), 'quiet')]));
  };
  const bearBox = (cid, nid) => {
    const b = bearing(cid, nid);
    if (!b.length) return null;
    const sum = GROUPS.map(([s, name]) => [b.filter(l => l.stance === s).length, name]).filter(x => x[0]).map(x => `${x[0]} ${x[1].toLowerCase()}`).join(' · ');
    return el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Bearing'), el('span', {}, sum)),
      b.map(l => el('button', {class: 'row hue', style: hueStyle(l), 'data-pop': true, onclick: e => Pop.open(popNow.anchor, () => layerView(l))},
        el('span', {class: 'g', html: glyph(l.stance)}), el('span', {class: 'tx'}, el('b', {}, l.title), el('i', {}, `${STANCE[l.stance]} · ${l.author}`)))));
  };
  /* what an item is, why it was kept, and where it sits */
  function itemView(it, cid) {
    const d = DAYBY[it.on], others = CHAINS.filter(c => !it.fits.some(f => f.chain === c.id));
    const reason = el('dd', {}, it.why, it.priv ? (agent.here ? el('em', {html: '<b>From agent</b>'}, it.priv) : el('em', {}, 'Your agent is away, so the rest cannot be shown.')) : null);
    return el('div', {class: 'ins'},
      el('div', {class: 'ins-h'}, kindTag(it.kind), el('span', {}, `${FORMS[it.form]} · ${it.at}`), el('span', {class: 'sp'}), xBtn()),
      el('h3', {class: 'ins-t'}, it.title),
      el('p', {class: 'ins-s'}, `${it.source} · ${fmt.wd(it.on)} ${fmt.day(it.on)}`),
      el('dl', {class: 'ins-f'}, el('dt', {}, 'Reason'), reason,
        el('dt', {}, 'Slice'), el('dd', {}, `One of ${d.kept} kept from ${d.arrived}`, it.more ? el('em', {}, `${it.more} repeats folded into it`) : null)),
      el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Chains')),
        it.fits.length ? it.fits.map(f => fitRow(it, f)) : el('p', {class: 'none'}, 'Fits no chain yet. Your agent keeps it in case one grows around it.'),
        others.length ? el('div', {class: 'row'}, el('span', {class: 'tx'}, el('i', {}, 'Add to')),
          el('span', {class: 'acts'}, others.map(c => btn(c.title, () => Store.place(it, c.id), 'hue', hueStyle(c) + ';background:var(--tint);color:var(--text)')))) : null),
      cid ? bearBox(cid, it.id) : null);
  }
  const INV = {led_to: 'Led on from', supports: 'Supported by', contradicts: 'Contradicted by', related: 'Related to'};
  function nodeView(cid, n) {
    if (n.item) return itemView(n.item, cid);
    const c = CH[cid] || LY[cid], links = CH[cid] ? linksOf(cid, false) : c.links;
    const lines = links.filter(l => l.from === n.id || l.to === n.id).map(l => l.from === n.id ? `${RELS[l.rel]} ${labelOf(cid, l.to)}` : `${INV[l.rel]} ${labelOf(cid, l.from)}`);
    return el('div', {class: 'ins'},
      el('div', {class: 'ins-h'}, kindTag(n.kind, c), el('span', {}, fmt.day(n.on)), el('span', {class: 'sp'}), xBtn()),
      el('h3', {class: 'ins-t'}, n.label),
      el('p', {class: 'ins-s'}, n.source),
      el('dl', {class: 'ins-f'}, el('dt', {}, 'Chain'), el('dd', {}, c.title, c.author ? el('em', {}, c.author) : null),
        lines.length ? [el('dt', {}, 'Links'), el('dd', {}, lines.map((t, i) => i ? el('em', {style: 'color:var(--ink)'}, t) : t))] : null),
      CH[cid] ? bearBox(cid, n.id) : null);
  }
  function layerView(l) {
    const kids = attached(l.id), host = CH[l.target] || LY[l.target];
    return el('div', {class: 'ins'},
      el('div', {class: 'ins-h'}, el('span', {class: 'tagk hue', style: hueStyle(l), html: glyph(l.stance)}, STANCE[l.stance]), el('span', {}, l.author), el('span', {class: 'sp'}), xBtn()),
      el('h3', {class: 'ins-t'}, l.title),
      el('p', {class: 'ins-s', style: 'color:var(--ink);font-size:13px;line-height:1.45;padding-top:4px'}, l.claim),
      el('dl', {class: 'ins-f'}, el('dt', {}, 'Bears on'), el('dd', {}, [...new Set(l.touches.map(t => labelOf(l.target, t.node)))].map((t, i) => i ? el('em', {style: 'color:var(--ink)'}, t) : t),
        el('em', {}, `in ${host.title}`))),
      el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Nodes'), el('span', {}, l.nodes.length)),
        el('ul', {class: 'ins-list'}, l.nodes.map(n => el('li', {html: glyph(n.kind)}, n.label, el('span', {}, fmt.day(n.on))))),
        kids.length ? [el('div', {class: 'grp-t cap'}, el('span', {}, 'Attached')), kids.map(k => el('button', {class: 'row hue', style: hueStyle(k), 'data-pop': true, onclick: () => Pop.open(popNow.anchor, () => layerView(k))},
          el('span', {class: 'g', html: glyph(k.stance)}), el('span', {class: 'tx'}, el('b', {}, k.title), el('i', {}, `${STANCE[k.stance]} · ${k.author}`))))] : null));
  }
  function chainView(c, extra) {
    const ns = nodesOf(c.id, false), at = attached(c.id);
    const lean = GROUPS.map(([s, name]) => [at.filter(l => l.stance === s).length, name]).filter(x => x[0]).map(x => `${x[0]} ${x[1].toLowerCase()}`).join(' · ');
    return el('div', {class: 'ins'},
      el('div', {class: 'ins-h'}, el('span', {class: 'tagk hue', style: hueStyle(c), html: glyph('chain')}, 'Chain'), el('span', {}, c.open ? 'Public' : 'Private'), el('span', {class: 'sp'}), xBtn()),
      el('h3', {class: 'ins-t'}, c.title),
      el('p', {class: 'ins-s', style: 'color:var(--ink);font-size:13px;line-height:1.45;padding-top:4px'}, c.claim),
      el('dl', {class: 'ins-f'}, el('dt', {}, 'Nodes'), el('dd', {}, `${ns.length}, ${ns.filter(n => n.item).length} of them from this week`),
        el('dt', {}, 'Held'), el('dd', {}, String(onChain(c.id, true).filter(x => x.st === 'held').length)),
        el('dt', {}, 'Attached'), el('dd', {}, lean || 'Nothing yet')),
      extra ? el('div', {class: 'ins-b', style: 'padding:8px'}, extra) : null);
  }
  const ln = dash => `<svg class="ln" viewBox="0 0 34 10" aria-hidden="true"><path d="M2 5h30" fill="none" stroke="currentColor" stroke-linecap="round" ${dash}/></svg>`;
  const keyView = () => el('div', {class: 'ins'},
    el('div', {class: 'ins-h'}, el('span', {class: 'cap'}, 'Key'), el('span', {class: 'sp'}), xBtn()),
    el('div', {class: 'grp-t cap'}, el('span', {}, 'Kinds')),
    [['fact', 'Happened or was measured'], ['signal', 'A move that hints ahead'], ['hype', 'Loud, with little behind it']].map(([k, t]) =>
      el('div', {class: 'keyline', html: glyph(k)}, KINDS[k], el('span', {}, t))),
    el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Links')),
      [['Led to', 'stroke-width="3.5" opacity=".55"', 'The Spine'], ['Supports', 'stroke-width="1.4"', 'Solid'], ['Contradicts', 'stroke-width="1.4" stroke-dasharray="4 3.5"', 'Broken'], ['Related', 'stroke-width="1.7" stroke-dasharray=".5 4.5"', 'Dotted']]
        .map(([n, d, t]) => el('div', {class: 'keyline', html: ln(d)}, n, el('span', {}, t)))),
    el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Colour')),
      el('p', {class: 'none'}, 'Each chain has one colour. An item is a white chip until it is placed, then it takes its chain’s colour.')));
  const logView = () => {
    const c = Store.counts();
    return el('div', {class: 'ins'},
      el('div', {class: 'ins-h'}, el('span', {class: 'cap'}, 'Agent'), el('span', {}, agent.here ? 'Here on this device' : 'Away'), el('span', {class: 'sp'}), xBtn()),
      el('dl', {class: 'ins-f'}, el('dt', {}, 'Week'), el('dd', {}, `${DAYS.reduce((s, d) => s + d.arrived, 0)} arrived, ${ITEMS.length} kept`),
        el('dt', {}, 'Now'), el('dd', {}, `${c.placed} placed · ${c.held} held · ${c.loose} loose`)),
      el('div', {class: 'ins-b'}, el('div', {class: 'grp-t cap'}, el('span', {}, 'Latest')),
        el('ul', {class: 'ins-list'}, log.slice(0, 7).map(l => el('li', {style: 'align-items:flex-start'},
          el('div', {style: 'min-width:0;color:var(--ink)'}, `${l.by === 'you' ? 'You placed' : l.held ? 'Held' : 'Placed'} ${l.text}`), el('span', {style: 'white-space:nowrap'}, l.now ? 'Now' : l.when))))));
  };

  /* ---- shared pieces of screen ---- */
  const funnel = d => el('div', {class: 'funnel'}, el('span', {}, el('b', {class: 'num'}, d.arrived), ' arrived'),
    el('span', {class: 'fbar', title: `${d.repeats} repeats, ${d.arrived - d.repeats - d.kept} off topic, ${d.kept} kept`},
      el('i', {class: 'f-rep', style: `flex:${d.repeats}`}), el('i', {class: 'f-off', style: `flex:${d.arrived - d.repeats - d.kept}`}), el('i', {class: 'f-kept', style: `flex:${d.kept}`})),
    el('span', {}, el('b', {class: 'num'}, d.kept), ' kept'));
  const marks = (it, withPlace) => it.fits.length
    ? it.fits.filter(f => Store.stateOf(it, f) !== 'skipped').map(f => {
        const c = CH[f.chain], st = Store.stateOf(it, f);
        return el('span', {class: 'mark hue' + (st === 'held' ? ' wait' : ''), style: hueStyle(c), 'data-fit': c.id}, c.title, el('small', {}, RELS[f.rel].toLowerCase()),
          st === 'held' && withPlace ? el('button', {class: 'place', 'data-pop': true, onclick: e => { e.stopPropagation(); Store.place(it, c.id); }}, 'Place') : null);
      })
    : [el('span', {class: 'mark none'}, 'Loose')];
  /* the full card: kind, where it came from, the one line of why, and where it sits */
  const card = (it, o = {}) => {
    const e = el('div', {class: `item k-${it.kind}`, 'data-item': it.id, 'data-pop': true, role: 'button', tabindex: 0},
      el('span', {class: 'it-top'}, el('span', {class: 'kind', html: glyph(it.kind)}, KINDS[it.kind]), el('span', {class: 'it-at'}, o.day ? `${fmt.wd(it.on)} ${it.at}` : it.at)),
      el('span', {class: 'it-t'}, it.title),
      el('span', {class: 'it-m'}, `${FORMS[it.form]} · ${it.source}`),
      el('span', {class: 'it-w'}, it.why),
      el('span', {class: 'marks'}, marks(it, true)));
    const open = () => Pop.open(e, () => itemView(it), on => e.classList.toggle('sel', on));
    e.addEventListener('click', open);
    e.addEventListener('keydown', ev => { if (ev.key === 'Enter' || ev.key === ' ') { ev.preventDefault(); open(); } });
    return e;
  };
  const pill = (n, c, o = {}) => el('button', {class: `pill hue k-${n.kind}` + (n.held || o.plain ? ' plain' : '') + (o.ctr ? ' ctr' : '') + (o.cls ? ' ' + o.cls : ''),
    style: hueStyle(c) + (o.style ? ';' + o.style : ''), 'data-pop': true, 'data-node': o.key || n.id,
    html: (n.kind === 'point' ? '' : glyph(n.kind)) + `<span>${n.label}</span>` + (o.tail || '')});

  /* everything off the Spine hangs from it by its relation: solid supports, broken contradicts, dotted related */
  /* the Spine runs as far as the chain has led; a hairline carries on to whatever still hangs beyond it */
  function spine(g, x, sp, all) {
    const a = Math.min(...sp), b = Math.max(...sp), a0 = Math.min(a, ...all), b0 = Math.max(b, ...all);
    if (a0 < a || b0 > b) sv('path', {class: 'spine thin dimmable', d: `M${x} ${a0}V${b0}`}, g);
    sv('path', {class: 'spine dimmable', d: `M${x} ${a}V${b}`}, g);
  }
  function stub(g, rel, x, cx, y, key, wait) {
    const d = x < cx ? -1 : 1, w = wait ? ' wait' : '';
    sv('path', {class: `link r-${rel} dimmable${w}`, 'data-st': key, d: `M${x} ${y}H${cx + d * (rel === 'led_to' ? 0 : rel === 'related' ? 4 : 10)}`}, g);
    if (rel === 'supports') sv('circle', {class: 'end dimmable' + w, 'data-st': key, cx: cx + d * 5, cy: y, r: 2.6}, g);
    if (rel === 'contradicts') sv('path', {class: 'end x dimmable' + w, 'data-st': key, d: `M${cx + d * 2.5} ${y - 3}l${d * 6} 6m0 -6l${-d * 6} 6`}, g);
  }

  /* an element flies from one place to another, then is gone; used when an item is placed */
  function fly(node, from, to, ms = 480) {
    if (reduce.matches || !from || !to || !from.width) return Promise.resolve();
    const g = node.cloneNode(true);
    g.classList.add('flying');
    g.style.cssText += `;left:${from.left}px;top:${from.top}px;width:${from.width}px;height:${from.height}px;transform:none`;
    document.body.append(g);
    const dx = to.left - from.left, dy = to.top + to.height / 2 - from.top - from.height / 2, s = clamp(to.width / from.width, .35, 1);
    return g.animate([{transform: 'none', opacity: 1}, {opacity: 1, offset: .7}, {transform: `translate(${dx}px,${dy}px) scale(${s})`, opacity: 0}],
      {duration: ms, easing: 'cubic-bezier(.77,0,.175,1)'}).finished.then(() => g.remove(), () => g.remove());
  }
  /* pick an item up and set it down on a chain: the one gesture for placing by hand */
  function draggable(node, onDrop) {
    node.setAttribute('data-drag', '');
    let st = null;
    const hit = e => { const t = document.elementsFromPoint(e.clientX, e.clientY).find(x => x.closest && x.closest('[data-drop]')); return t ? t.closest('[data-drop]') : null; };
    node.addEventListener('pointerdown', e => { if (e.button || !fine.matches) return; st = {x: e.clientX, y: e.clientY, id: e.pointerId, ghost: null, over: null}; });
    addEventListener('pointermove', e => {
      if (!st || e.pointerId !== st.id) return;
      if (!st.ghost) {
        if (Math.hypot(e.clientX - st.x, e.clientY - st.y) < 6) return;
        Pop.close();
        const r = node.getBoundingClientRect();
        st.ghost = node.cloneNode(true); st.ghost.classList.add('dragghost');
        st.ghost.style.cssText += `;width:${Math.min(r.width, 300)}px;height:auto`;
        document.body.append(st.ghost); document.body.classList.add('placing'); node.classList.add('lifted');
      }
      st.ghost.style.left = e.clientX + 'px'; st.ghost.style.top = e.clientY + 'px';
      const over = hit(e);
      if (over !== st.over) { if (st.over) st.over.classList.remove('drop-on'); if (over) over.classList.add('drop-on'); st.over = over; }
    });
    const end = (e, let_go) => {
      if (!st || e.pointerId !== st.id) return;
      const s = st; st = null;
      if (!s.ghost) return;
      const over = let_go && hit(e);   // it lands where it was let go
      s.ghost.remove(); document.body.classList.remove('placing'); node.classList.remove('lifted');
      if (s.over) s.over.classList.remove('drop-on');
      const swallow = ev => { ev.stopPropagation(); ev.preventDefault(); };   // the press that ended a drag is not a click
      node.addEventListener('click', swallow, true);
      setTimeout(() => node.removeEventListener('click', swallow, true), 0);
      if (over) onDrop(over.dataset.drop, e);
    };
    addEventListener('pointerup', e => end(e, true)); addEventListener('pointercancel', e => end(e, false));
  }

  /* ---- top bar, tabs, the agent's chip ---- */
  function bar(o) {
    const tabs = (list, where) => el('div', {class: 'seg', role: 'tablist'}, list.map(t => el('button', {role: 'tab', 'data-tab': t.id, 'aria-selected': 'false', onclick: () => go(t.id)}, t.label)));
    const agentChip = el('button', {class: 'chip agent', 'data-pop': true, onclick: e => Pop.open(agentChip, logView)}, el('i'), 'Agent', el('small'));
    const head = el('header', {class: 'bar'},
      el('a', {class: 'chip home', href: 'index.html', 'aria-label': 'Designs', html: glyph('chain')}, el('span', {}, 'Designs')),
      el('div', {class: 'heading'}, el('h1', {}, ME.name), el('p', {}, el('span', {}, `${CHAINS.length} chains`), el('span', {}, `${ME.feeds} feeds`), el('span', {class: 'cap', style: 'align-self:center'}, o.name))),
      tabs(o.tabs), agentChip);
    const foot = el('nav', {class: 'tabbar'}, tabs(o.phoneTabs || o.tabs));
    document.body.append(head, foot, pop);
    const paint = () => {
      const c = Store.counts();
      agentChip.classList.toggle('away', !agent.here);
      agentChip.querySelector('small').textContent = agent.here ? `${c.placed} placed · ${c.held} held` : 'Away';
    };
    let now = null;
    function go(id) {
      if (phone.matches === false && !o.tabs.some(t => t.id === id)) id = o.tabs[0].id;
      now = id; Pop.close();
      document.body.dataset.view = id;
      document.querySelectorAll('[data-tab]').forEach(b => b.setAttribute('aria-selected', String(b.dataset.tab === id)));
      o.onTab(id);
    }
    Store.on(paint); paint();
    return {go, get now() { return now; }};
  }
  /* zoom, the day being looked at, and the key */
  function tools(o) {
    const b = (label, name, fn, cls) => el('button', {'aria-label': label, class: cls, html: name ? glyph(name) : null, onclick: fn}, name ? null : label);
    const now = el('span', {class: 'now'});
    const prev = b('Earlier day', 'left', () => o.onDay(-1)), next = b('Later day', 'right', () => o.onDay(1));
    const keyB = b('Key', null, () => Pop.open(keyB, keyView));
    keyB.dataset.pop = true;
    const t = el('div', {class: 'tools card'},
      o.pz ? [b('Zoom out', 'minus', () => o.pz.nudge(.8), 'zoom'), b('Zoom in', 'plus', () => o.pz.nudge(1.25), 'zoom'), b('Fit', null, o.onFit, 'fitb'), el('span', {class: 'sep fitb'})] : null,
      prev, now, next, el('span', {class: 'sep'}), keyB);
    const set = i => { now.textContent = `${fmt.wd(DAYS[i].on)} ${fmt.day(DAYS[i].on)}`; prev.disabled = i === 0; next.disabled = i === DAYS.length - 1; };
    return {el: t, set};
  }

  /* ---- topics and secrets: who can read what ---- */
  function steer(title, lede) {
    const root = el('section', {class: 'view steer', hidden: true});
    const draw = () => {
      const sw = (label, sub, on, fn, hue) => el('button', {class: 'row' + (hue != null ? ' hue' : ''), style: hue != null ? `--h:${hue}` : null, role: 'switch', 'aria-checked': String(on), onclick: fn},
        el('span', {class: 'tx'}, el('b', {}, label), el('i', {}, sub)), el('span', {class: 'sw'}));
      const adder = (ph, fn) => { const i = el('input', {placeholder: ph, 'aria-label': ph, maxlength: 80}); const add = () => { const v = i.value.trim(); if (v) { fn(v); draw(); } };
        i.addEventListener('keydown', e => { if (e.key === 'Enter') add(); }); return el('div', {class: 'add'}, i, btn('Add', add)); };
      const pub = CHAINS.filter(c => c.open), priv = CHAINS.filter(c => !c.open);
      const chainRow = c => el('div', {class: 'row hue', style: hueStyle(c)}, el('span', {class: 'g', html: glyph('chain')}), el('span', {class: 'tx'}, el('b', {}, c.title), el('i', {class: 'wrap'}, c.claim)));
      root.replaceChildren(el('div', {class: 'steer-in'},
        el('header', {}, el('h2', {}, title), el('p', {}, lede)),
        el('div', {class: 'zones'},
          el('div', {class: 'zone'}, el('h3', {}, 'Public'), el('p', {class: 'who'}, 'Anyone can read this.'),
            el('div', {class: 'box card'}, el('h4', {}, 'Chains'), pub.map(chainRow),
              el('p', {class: 'hint'}, `${attached('ps').length} chains by other people are attached to it. Their owners chose a stance; nothing on your chain changed.`))),
          el('div', {class: 'zone'}, el('h3', {}, 'Site'), el('p', {class: 'who'}, 'You and Chainagent can read this.'),
            el('div', {class: 'box card'},
              el('h4', {}, 'Topics'),
              el('div', {class: 'topics'}, TOPICS.map(t => el('span', {class: 'topic'}, t.name,
                el('span', {class: 'dots'}, t.chains.map(id => el('i', {class: 'hue', style: hueStyle(CH[id]), title: CH[id].title}))),
                el('button', {'aria-label': `Remove ${t.name}`, html: glyph('x'), onclick: () => { TOPICS.splice(TOPICS.indexOf(t), 1); draw(); }})))),
              adder('Add a topic', v => TOPICS.push({name: v, chains: []})),
              el('h4', {}, 'Placing'),
              ['fact', 'signal', 'hype'].map(k => sw(KINDS[k], rules[k] ? 'Your agent places it alone' : 'Your agent asks first', rules[k], () => { Store.setRule(k, !rules[k]); draw(); })),
              el('h4', {}, 'Chains'), priv.map(chainRow),
              el('h4', {}, 'Feed'),
              el('p', {class: 'hint'}, `${ME.feeds} feeds, and every kept item with its one line of reason. Your agent writes each reason knowing the site can read it, so it leaves private notes out.`))),
          el('div', {class: 'wall', role: 'separator'}),
          el('div', {class: 'zone z-agent'}, el('h3', {}, 'Agent'), el('p', {class: 'who'}, 'Held by your agent alone. Chainagent never receives it.'),
            el('div', {class: 'box'},
              sw('Agent', agent.here ? 'Here on this device' : 'Away', agent.here, () => { Store.setAgent(!agent.here); draw(); }, 150),
              agent.here ? [
                el('h4', {}, 'Priors'), PRIORS.map(p => el('div', {class: 'prior'}, p)),
                adder('Add a prior', v => PRIORS.push(v)),
                el('h4', {}, 'Notes'), NOTES.map(n => el('div', {class: 'row'}, el('span', {class: 'tx'}, el('b', {}, n.title), el('i', {}, n.sub))))
              ] : el('p', {class: 'away-note'}, 'Your agent is away. This side is empty because the site has no copy to show.')),
            el('p', {class: 'truth'}, 'This side is drawn by your agent on this device. Priors and notes go from here to your agent and nowhere else, so nobody at Chainagent can read them.')))));
    };
    draw();
    return {el: root, draw};
  }

  /* the switches for the public chains attached to a chain, grouped by the stance their owners chose */
  function layerRows(cid, on, toggle) {
    const row = (l, sub) => el('button', {class: 'row hue' + (sub ? ' sub' : ''), style: hueStyle(l), role: 'switch', 'aria-checked': String(on.has(l.id)), onclick: () => toggle(l)},
      el('span', {class: 'g', html: glyph(l.stance)}), el('span', {class: 'tx'}, el('b', {}, l.title), el('i', {}, sub ? `${STANCE[l.stance]} ${LY[l.target].title}` : l.author)), el('span', {class: 'sw'}));
    return GROUPS.flatMap(([s, name]) => {
      const ls = attached(cid).filter(l => l.stance === s);
      return ls.length ? [el('div', {class: 'grp-t cap'}, el('span', {}, name)), ...ls.flatMap(l => [row(l), ...attached(l.id).map(k => row(k, true))])] : [];
    });
  }
  const kindCounts = items => el('div', {class: 'kinds'}, ['fact', 'signal', 'hype'].map(k =>
    el('span', {class: 'kind', html: glyph(k)}, el('b', {class: 'num'}, items.filter(i => i.kind === k).length), KINDS[k])));
  Store.on(() => Pop.refresh());

  const entered = root => { root.classList.add('fresh'); requestAnimationFrame(() => requestAnimationFrame(() => root.classList.remove('fresh'))); };

  return {el, sv, clamp, reduce, phone, fine, glyph, fmt, STANCE, GROUPS, CH, LY, IT, DAYBY, WEEK, hueStyle, itemsOf, Store, nodesOf, linksOf, labelOf, bearing, attached, bearBadge,
    layout, panzoom, spine, stub, Pop, itemView, nodeView, layerView, chainView, keyView, funnel, marks, card, pill, fly, draggable, bar, tools, steer, entered, btn, xBtn, layerRows, kindCounts};
})();
