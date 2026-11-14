/* Side River: the feed and the chains share one clock. */
(() => {
  'use strict';
  const {el, sv, CH, LY, IT, Store, Pop, fmt, hueStyle, glyph, phone, reduce, clamp} = FC;
  const RX = 78, RW = 330, PITCH = 330;
  const xsOf = {}, on = new Set(LAYERS.map(l => l.id));
  let L, worldW = 0, day = DAYS.length - 1, open = null, focusT = null;

  const stage = el('div', {class: 'stage'}), world = el('div', {class: 'world'}), lines = sv('svg', {class: 'lines'});
  const heads = el('div', {class: 'heads'}), panel = el('aside', {class: 'panel card', hidden: true}), list = el('section', {class: 'view feedlist'});
  stage.append(world);
  const pz = FC.panzoom(stage, world, {min: .3, max: 2, onView: placeHeads, onDrag: Pop.close});
  const tools = FC.tools({pz, onFit: () => { if (open) setOpen(null); else home(true); }, onDay: d => setDay(day + d)});
  const steer = FC.steer('Steer', 'Your topics decide what the river carries. Your priors decide what your agent keeps from it. The two are held in different places.');
  document.body.append(stage, heads, panel, tools.el, list, steer.el);

  const yOf = (cid, id) => L.y.get(IT[id] ? id : cid + ':' + id);

  function draw() {
    const ph = phone.matches, x0 = ph ? 150 : RX + RW + 128;
    CHAINS.forEach((c, i) => xsOf[c.id] = x0 + PITCH * i);
    L = FC.layout([...ITEMS.map(it => ({key: it.id, on: it.on, at: it.at, col: 'river'})),
      ...CHAINS.flatMap(c => c.nodes.map(n => ({key: c.id + ':' + n.id, on: n.on, col: c.id})))], {pitchOld: 38, pitchWeek: 58, head: 50, top: 20});
    worldW = x0 + PITCH * CHAINS.length - 30;
    world.classList.toggle('no-river', ph);
    if (open) world.dataset.open = open; else delete world.dataset.open;
    world.style.width = worldW + 'px'; world.style.height = L.height + 'px';
    lines.setAttribute('width', worldW); lines.setAttribute('height', L.height);
    lines.replaceChildren(); world.replaceChildren();

    CHAINS.forEach(c => world.append(el('div', {class: 'dropcol hue', 'data-drop': c.id, style: `${hueStyle(c)};left:${xsOf[c.id] - 26}px;top:0;width:${PITCH - 24}px;height:${L.height}px`})));
    const wk = L.plane(DAYS[0].on);
    world.append(el('div', {class: 'bed', style: `left:${RX - 8}px;top:${wk.top}px;width:${RW + 16}px;height:${L.height - wk.top - 8}px`}), lines);

    L.planes.forEach(p => {
      const i = DAYS.findIndex(d => d.on === p.on);
      if (!p.week) return world.append(el('div', {class: 'when', style: `left:0;width:64px;top:${p.mid}px`}, fmt.day(p.on)));
      sv('path', {class: 'plane-l', d: `M0 ${p.top - 9}H${worldW}`}, lines);
      world.append(el('div', {class: 'when wk' + (i === day ? ' now' : ''), 'data-day': i, style: `left:0;width:64px;top:${p.top + 25}px`}, el('b', {}, fmt.wd(p.on)), ' ' + fmt.day(p.on)),
        el('div', {class: 'dayhead', style: `left:${RX}px;width:${RW}px;top:${p.top + 25}px`}, FC.funnel(DAYS[i])));
    });

    /* the river: what was kept, each on a row of its own, with a hairline to every place it has on a chain */
    ITEMS.forEach((it, i) => {
      const y = L.y.get(it.id), live = it.fits.filter(f => Store.stateOf(it, f) !== 'skipped');
      const e = el('div', {class: `rv k-${it.kind} enter`, 'data-item': it.id, 'data-pop': true, role: 'button', tabindex: 0, 'aria-label': `${KINDS[it.kind]}: ${it.title}`, style: `left:${RX}px;width:${RW}px;top:${y}px;--i:${i}`},
        el('span', {class: 'rv-1', html: glyph(it.kind)}, el('b', {}, it.title), el('i', {}, it.source)),
        el('span', {class: 'rv-2'}, it.why),
        el('span', {class: 'rv-d'}, live.length ? live.map(f => el('i', {class: 'hue' + (Store.stateOf(it, f) === 'held' ? ' wait' : ''), style: hueStyle(CH[f.chain])})) : el('em', {}, 'Loose')));
      e.addEventListener('click', () => inspect(e, {item: it}));
      e.addEventListener('keydown', ev => { if (ev.key === 'Enter' || ev.key === ' ') { ev.preventDefault(); inspect(e, {item: it}); } });
      FC.draggable(e, cid => Store.place(it, cid));
      world.append(e);
      live.slice().sort((a, b) => xsOf[b.chain] - xsOf[a.chain]).forEach(f => {
        const held = Store.stateOf(it, f) === 'held';
        sv('path', {class: 'rline hue dimmable draw' + (held ? ' wait' : ''), style: `${hueStyle(CH[f.chain])};--i:${i}`, 'data-rl': `${it.id}@${f.chain}`, 'data-col': f.chain,
          d: `M${RX + RW + 6} ${y}H${xsOf[f.chain] - 8}`}, lines);
      });
    });

    /* the chains: a Spine down each column, a station for each step on it, and everything else hung off it by its relation */
    heads.replaceChildren();
    if (!ph) heads.append(el('div', {class: 'colhead', 'data-x': RX, 'data-w': RW}, el('b', {}, 'River'),
      el('span', {}, `${DAYS.reduce((s, d) => s + d.arrived, 0)} arrived this week, ${ITEMS.length} kept`)));
    CHAINS.forEach(c => {
      const xs = xsOf[c.id], ns = FC.nodesOf(c.id), ls = FC.linksOf(c.id), g = sv('g', {class: 'hue', style: hueStyle(c), 'data-col': c.id}, lines);
      const sp = ns.filter(n => n.spine).map(n => yOf(c.id, n.id));
      FC.spine(g, xs, sp, ns.map(n => yOf(c.id, n.id)));
      ns.forEach((n, i) => {
        const y = yOf(c.id, n.id), k = `${c.id}:${n.id}`, wait = n.held ? ' wait' : '';
        let x = xs + 14;
        if (n.spine) sv('circle', {class: 'station dimmable', cx: xs, cy: y, r: 4.5}, g);
        else {
          const l = ls.find(l => l.from === n.id) || ls.find(l => l.to === n.id), rel = l ? l.rel : 'related';
          x = xs + 40;
          sv('path', {class: `link r-${rel} dimmable${wait}`, 'data-st': k, d: `M${xs + (rel === 'related' ? 4 : 10)} ${y}H${x - 3}`}, g);
          if (rel === 'supports') sv('circle', {class: 'end dimmable' + wait, 'data-st': k, cx: xs + 5, cy: y, r: 2.6}, g);
          if (rel === 'contradicts') sv('path', {class: 'end x dimmable' + wait, 'data-st': k, d: `M${xs + 2.5} ${y - 3}l6 6m0 -6l-6 6`}, g);
        }
        const p = FC.pill(n, c, {key: k, cls: 'enter', tail: open === c.id ? FC.bearBadge(c.id, n.id, on) : '', style: `left:${x}px;top:${y}px;--i:${n.item ? ITEMS.indexOf(n.item) : i}`});
        p.dataset.col = c.id;
        p.addEventListener('click', () => inspect(p, {cid: c.id, node: n}));
        world.append(p);
      });
      if (open === c.id) strands(c, g, new Set(ns.filter(n => !n.held).map(n => n.id)));
      heads.append(el('button', {class: 'colhead hue', style: hueStyle(c), 'data-x': xs - 12, 'data-w': 286, 'aria-pressed': String(open === c.id), onclick: () => setOpen(open === c.id ? null : c.id)},
        el('b', {html: glyph('chain')}, c.title), el('span', {}, c.claim)));
    });
    placeHeads(pz.v);
    paintFocus();
  }

  function strands(c, g, present) {
    const act = LAYERS.filter(l => on.has(l.id) && (l.target === c.id || (LY[l.target] && LY[l.target].target === c.id && on.has(l.target)))), xOf = {};
    act.forEach((l, i) => {
      const x = xOf[l.id] = xsOf[c.id] - 16 - 11 * i, parent = LY[l.target];
      const ids = l.touches.flatMap(t => parent ? parent.touches.filter(p => p.from === t.node).map(p => p.node) : [t.node]).filter(id => present.has(id));
      const ys = [...new Set(ids.map(id => yOf(c.id, id)))].sort((a, b) => a - b);
      if (!ys.length) return;
      const h = sv('g', {class: 'hue strand-g', style: `${hueStyle(l)};--i:${i}`, 'data-pop': ''}, g), tx = parent && xOf[parent.id] ? xOf[parent.id] : xsOf[c.id], d = `M${x} ${ys[0] - 22}V${ys[ys.length - 1]}`;
      sv('path', {class: `strand s-${l.stance}`, d}, h);
      ys.forEach(y => {
        sv('path', {class: `twig s-${l.stance}`, d: `M${x} ${y}H${tx - 6}`}, h);
        if (l.stance === 'neither') sv('path', {class: 'bead s-neither', d: `M${x} ${y - 5}l5 5-5 5-5-5z`}, h);
        else sv('circle', {class: `bead s-${l.stance}`, cx: x, cy: y, r: 4}, h);
      });
      const hit = sv('path', {class: 'strand-hit', d}, h);
      hit.addEventListener('click', () => Pop.open(hit, () => FC.layerView(l)));
    });
  }

  function placeHeads(v) {
    heads.querySelectorAll('.colhead').forEach(h => {
      const w = +h.dataset.w * v.k;
      h.style.left = +h.dataset.x * v.k + v.x + 'px'; h.style.width = Math.max(w, 110) + 'px';
      h.classList.toggle('narrow', w < 200);
    });
  }

  /* looking at one thing quiets the rest and lights what it is joined to */
  function inspect(anchor, t) { Pop.open(anchor, () => t.item ? FC.itemView(t.item) : FC.nodeView(t.cid, t.node), lit => { focusT = lit ? t : null; paintFocus(); }); }
  function paintFocus() {
    world.querySelectorAll('.lit,.sel').forEach(e => e.classList.remove('lit', 'sel'));
    world.classList.toggle('focusing', !!focusT);
    if (!focusT) return;
    const lit = (s, sel) => world.querySelectorAll(s).forEach(e => e.classList.add('lit', ...(sel ? ['sel'] : [])));
    const node = (cid, id, sel) => { lit(`[data-node="${cid}:${id}"]`, sel); lit(`[data-st="${cid}:${id}"]`); };
    const item = (it, sel) => { lit(`[data-item="${it.id}"]`, sel); it.fits.forEach(f => { lit(`[data-rl="${it.id}@${f.chain}"]`); node(f.chain, it.id); node(f.chain, f.to); }); };
    if (focusT.item) return item(focusT.item, true);
    const {cid, node: n} = focusT;
    if (n.item) item(n.item);
    node(cid, n.id, true);
    FC.linksOf(cid).forEach(l => { if (l.from === n.id) node(cid, l.to); if (l.to === n.id) node(cid, l.from); });
  }

  /* opening a chain: the others step back, and the public chains attached to it come in as strands */
  function setOpen(id) {
    open = id; Pop.close(); draw(); drawPanel();
    if (phone.matches) return;
    if (!id) return home(true);
    const W = stage.clientWidth - 304, x1 = xsOf[id] + 300, k = clamp(W / x1, .3, 1), H = stage.clientHeight, cy = (H / 2 - pz.v.y) / pz.v.k;
    pz.to({k, x: 16, y: H / 2 - cy * k});
  }
  function drawPanel() {
    panel.hidden = !open;
    if (!open) return;
    const all = LAYERS.filter(l => l.target === open || (LY[l.target] && LY[l.target].target === open));
    const set = v => { all.forEach(l => v ? on.add(l.id) : on.delete(l.id)); draw(); drawPanel(); };
    panel.replaceChildren(
      el('div', {class: 'panel-h', onclick: e => { if (phone.matches && !e.target.closest('button')) panel.classList.toggle('open'); }},
        el('h2', {}, 'Layers', el('small', {}, all.length ? `${all.filter(l => on.has(l.id)).length} of ${all.length}` : CH[open].title)),
        all.length ? el('div', {class: 'seg'}, el('button', {onclick: () => set(true)}, 'All'), el('button', {onclick: () => set(false)}, 'None')) : null,
        el('span', {class: 'chev', html: glyph('up')}), el('button', {class: 'xb', 'aria-label': 'Close', html: glyph('x'), onclick: () => setOpen(null)})),
      ...(all.length ? FC.layerRows(open, on, l => { on.has(l.id) ? on.delete(l.id) : on.add(l.id); draw(); drawPanel(); })
        : [el('p', {class: 'note', style: 'border:0;margin-top:0'}, 'No public chain is attached to this one yet. It is private, so nobody else can attach to it.')]),
      all.length ? el('p', {class: 'note'}, 'Each attached chain runs beside the Spine as a strand: solid if it supports, broken if it disputes, with a bead at every node it bears on.') : '');
  }

  const yFor = (p, k) => stage.clientHeight - (phone.matches ? 150 : 78) - (p.top + p.h) * k;
  function home(glide) {
    const W = stage.clientWidth, ph = phone.matches, w = ph ? 150 + PITCH - 60 : worldW, k = clamp((W - (ph ? 10 : 32)) / w, .3, 1);
    pz.to({k, x: ph ? 5 : Math.max(16, (W - w * k) / 2), y: yFor(L.plane(DAYS[day].on), k)}, glide);
  }
  function setDay(i) {
    day = clamp(i, 0, DAYS.length - 1);
    tools.set(day);
    world.querySelectorAll('.when.wk').forEach(w => w.classList.toggle('now', +w.dataset.day === day));
    pz.to({y: yFor(L.plane(DAYS[day].on), pz.v.k)});
    drawList();
  }
  function drawList() {
    const d = DAYS[day], items = FC.itemsOf(d.on);
    list.replaceChildren(el('div', {class: 'slice'}, el('h2', {}, fmt.long(d.on)), FC.funnel(d), FC.kindCounts(items)), el('div', {class: 'cards'}, items.map(it => FC.card(it))));
  }

  Store.on(ev => {
    draw(); drawList();
    if (ev.type !== 'place' || reduce.matches || phone.matches) return;
    /* the item slides along its row from the river to its place, and its hairline follows */
    const p = world.querySelector(`[data-node="${ev.fit.chain}:${ev.item.id}"]`), ln = lines.querySelector(`[data-rl="${ev.item.id}@${ev.fit.chain}"]`);
    if (p) p.animate([{translate: `${RX + RW - parseFloat(p.style.left)}px 0`, opacity: .35}, {translate: '0 0', opacity: 1}], {duration: 620, easing: 'cubic-bezier(.23,1,.32,1)'});
    if (ln) { const len = ln.getTotalLength(); ln.animate([{strokeDasharray: `0 ${len}`}, {strokeDasharray: `${len} 0`}], {duration: 560, easing: 'cubic-bezier(.23,1,.32,1)'}); }
  });

  const ui = FC.bar({name: 'Side River', tabs: [{id: 'river', label: 'River'}, {id: 'steer', label: 'Steer'}],
    phoneTabs: [{id: 'river', label: 'River'}, {id: 'chains', label: 'Chains'}, {id: 'steer', label: 'Steer'}],
    onTab: id => { steer.el.hidden = id !== 'steer'; if (id !== 'steer') { draw(); home(false); } }});
  const start = () => { draw(); drawList(); drawPanel(); tools.set(day); ui.go(ui.now && (phone.matches || ui.now !== 'chains') ? ui.now : 'river'); };
  phone.addEventListener('change', start);
  addEventListener('resize', () => { if (ui.now !== 'steer') home(false); Pop.place(); });
  start();
  FC.entered(world);
})();
