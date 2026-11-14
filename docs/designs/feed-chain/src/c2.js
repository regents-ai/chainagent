/* Open Lake: one canvas. The lake lies underneath, her chains are lifted out of it, and other people's chains are laid over. */
(() => {
  'use strict';
  const {el, sv, CH, LY, IT, Store, Pop, fmt, hueStyle, glyph, phone, reduce, clamp} = FC;
  const OX = 780, XW = 2620, S = 140, P = 500, REACH = 250, ROOM = 370;
  const BASE = {ps: 0, rc: P, ss: 2 * P};
  const LCOL = {L1: 360, L2: 360, L8: 530, L5: 530, L3: -360, L4: -360, L7: -530, L6: -530};
  const LOOSE = {i12: ['ps', 255], i30: ['ps', 255], i14: ['ps', -255], i17: ['ps', -255], i21: ['ss', 255]};
  const EASE = 'cubic-bezier(.23,1,.32,1)';
  const on = new Set(), chainOn = {ps: true, rc: true, ss: true}, kindOn = {fact: true, signal: true, hype: true}, CX = {};
  let lake = true, day = DAYS.length - 1, L = null, pos = new Map(), focusT = null, panelOpen = false, spread = false, far = false, pinFar = false, tailG = null, lastL = new Set();

  const stage = el('div', {class: 'stage'}), world = el('div', {class: 'world'}), lines = sv('svg', {class: 'lines'});
  const heads = el('div', {class: 'heads'}), rail = el('div', {class: 'rail'}), strip = el('div', {class: 'strip card'}), panel = el('aside', {class: 'panel card open', hidden: true});
  stage.append(world);
  const pz = FC.panzoom(stage, world, {min: .22, max: 2, onView, onDrag: Pop.close});
  const tools = FC.tools({pz, onFit: fitAll, onDay: d => setDay(day + d)});
  const steer = FC.steer('Steer', 'Topics decide what reaches the lake. Priors decide what your agent lifts out of it. The site holds the first; only your agent holds the second.');
  document.body.append(stage, heads, rail, strip, panel, tools.el, steer.el);

  const keyOf = (cid, id) => IT[id] ? id : cid + ':' + id;
  const shown = () => chainOn.ps ? LAYERS.filter(l => on.has(l.id) && (CH[l.target] || on.has(l.target))) : [];
  const rng = s => () => { s = s + 0x6D2B79F5 | 0; let t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };

  /* where a kept item sits: on the chain that lifted it, or beside the chain it is held for, or in open water */
  function seat(it) {
    const live = it.fits.filter(f => Store.stateOf(it, f) !== 'skipped');
    const lit = live.find(f => Store.stateOf(it, f) === 'placed' && chainOn[f.chain]), hf = lit || live[0];
    if (hf) return {live, lit, hf, x: CX[hf.chain] + (hf === lit && hf.rel === 'led_to' ? 0 : hf.rel === 'contradicts' ? -S : S)};
    const [cid, dx] = LOOSE[it.id] || [it.fits[0].chain, 255];
    return {live, x: CX[cid] + dx};
  }
  function draw(anim) {
    const prev = pos, ls = shown(), lset = new Set(ls.map(l => l.id)), open = DAYS[day].on;
    pos = new Map(); spread = ls.length > 0;
    CHAINS.forEach(c => CX[c.id] = OX + BASE[c.id] + (spread && c.id !== 'ps' ? ROOM : 0));
    L = FC.layout([...ITEMS.map(it => ({key: it.id, on: it.on, at: it.at, col: 'lake'})),
      ...CHAINS.flatMap(c => c.nodes.map(n => ({key: c.id + ':' + n.id, on: n.on, col: c.id}))),
      ...LAYERS.flatMap(l => l.nodes.filter(n => !FC.WEEK.has(n.on)).map(n => ({key: l.id + ':' + n.id, on: n.on, col: l.id})))],
      {pitchOld: 34, pitchWeek: 38, pitchOpen: far ? 38 : 94, open, head: 12, gapOld: 6, gapWeek: 14, top: 40});
    const H = L.height + 80, now = L.plane(open), put = (k, x, y, on) => pos.set(k, {x, y, on});
    world.style.width = XW + 'px'; world.style.height = H + 'px';
    lines.setAttribute('width', XW); lines.setAttribute('height', H);
    lines.replaceChildren(); world.replaceChildren();
    world.append(el('div', {class: 'slice', style: `left:0;width:${XW}px;top:${now.top - 4}px;height:${now.h + 8}px`}));
    CHAINS.forEach(c => { if (chainOn[c.id]) world.append(el('div', {class: 'dropcol hue', 'data-drop': c.id, style: `${hueStyle(c)};left:${CX[c.id] - REACH}px;top:0;width:${REACH * 2}px;height:${H}px`})); });
    world.append(lines);
    L.planes.forEach(p => { if (p.week) sv('path', {class: 'plane-l', d: `M0 ${p.top - 7}H${XW}`}, lines); });
    if (lake) drawDots(sv('g', {}, lines));
    tailG = sv('g', {}, lines);

    /* her chains: a Spine down each, and each chain's own earlier nodes */
    const seats = new Map(ITEMS.map(it => [it.id, seat(it)]));
    CHAINS.forEach(c => {
      if (!chainOn[c.id]) return;
      const x = CX[c.id], g = sv('g', {class: 'hue', style: hueStyle(c)}, lines);
      const sp = [...c.nodes.filter(n => n.spine).map(n => L.y.get(c.id + ':' + n.id)),
        ...ITEMS.filter(it => { const s = seats.get(it.id); return s.lit && s.lit.chain === c.id && s.lit.rel === 'led_to'; }).map(it => L.y.get(it.id))];
      FC.spine(g, x, sp, [...c.nodes.map(n => L.y.get(c.id + ':' + n.id)), ...ITEMS.filter(it => kindOn[it.kind] && seats.get(it.id).live.some(f => f.chain === c.id)).map(it => L.y.get(it.id))]);
      c.nodes.forEach((n, i) => {
        const y = L.y.get(c.id + ':' + n.id), k = c.id + ':' + n.id, l = c.links.find(l => l.from === n.id && l.rel !== 'led_to');
        const nx = n.spine ? x : x + (l && l.rel === 'contradicts' ? -S : S);
        if (!n.spine) FC.stub(g, l ? l.rel : 'related', nx, x, y, k, false);
        put(k, nx, y, n.on);
        const p = FC.pill(n, c, {key: k, ctr: true, cls: 'enter', tail: c.id === 'ps' ? FC.bearBadge('ps', n.id, lset) : '', style: `left:${nx}px;top:${y}px;--i:${i}`});
        p.dataset.drop = k;
        p.addEventListener('click', () => inspect(p, {cid: c.id, node: n}));
        world.append(p);
      });
    });

    /* the lake's kept items: white until a chain that is switched on has lifted them */
    ITEMS.forEach((it, i) => {
      const s = seats.get(it.id), y = L.y.get(it.id), big = it.on === open && !far, muted = !kindOn[it.kind];
      put(it.id, s.x, y, it.on);
      pos.get(it.id).side = s.hf && s.x < CX[s.hf.chain] ? -1 : 1;
      if (!muted) s.live.forEach(f => {
        if (!chainOn[f.chain] || (f === s.lit && f.rel === 'led_to')) return;
        FC.stub(sv('g', {class: 'hue', style: hueStyle(CH[f.chain])}, lines), f.rel, s.x, CX[f.chain], y, `${it.id}@${f.chain}`, Store.stateOf(it, f) === 'held');
      });
      const also = s.live.filter(f => f !== s.hf && chainOn[f.chain]).map(f => `<i class="also hue${Store.stateOf(it, f) === 'held' ? ' wait' : ''}" style="${hueStyle(CH[f.chain])}"></i>`).join('');
      const badge = s.lit && s.lit.chain === 'ps' ? FC.bearBadge('ps', it.id, lset) : '';
      const p = FC.pill({id: it.id, kind: it.kind, label: it.title}, s.hf ? CH[s.hf.chain] : {hue: 260, grey: true}, {key: it.id, ctr: true, plain: !s.lit,
        cls: 'enter' + (big ? ' big' : '') + (muted ? ' mute' : ''), style: `left:${s.x}px;top:${y}px;--i:${i}`,
        tail: big ? `<em>${it.why}</em><i class="meta">${it.source} · ${it.at}${badge}</i>${also}` : badge + also});
      p.setAttribute('aria-label', `${KINDS[it.kind]}: ${it.title}`);
      if (s.lit) p.dataset.drop = s.lit.chain + ':' + it.id;
      p.addEventListener('click', () => inspect(p, {item: it, cid: s.lit && s.lit.chain}));
      FC.draggable(p, id => { const [cid, nid] = id.split(':'); Store.place(it, cid, 'you', nid); });
      world.append(p);
    });

    /* other people's public chains, laid over the same days */
    ls.forEach(l => {
      const x = CX.ps + LCOL[l.id], g = sv('g', {class: 'hue' + (lastL.has(l.id) ? '' : ' lyr'), style: hueStyle(l)}, lines), fresh = lastL.has(l.id) ? '' : ' lyr';
      const ys = l.nodes.map(n => {
        let y = L.y.get(l.id + ':' + n.id);
        if (y == null) { const t = l.touches.find(t => t.from === n.id), tp = t && pos.get(keyOf(l.target, t.node)); y = tp && tp.on === n.on ? tp.y : Math.min(...FC.itemsOf(n.on).map(i => L.y.get(i.id))); }
        put(l.id + ':' + n.id, x, y, n.on);
        return y;
      });
      const y0 = Math.min(...ys), y1 = Math.max(...ys);
      sv('path', {class: `strand s-${l.stance} dimmable`, 'data-st': 'ly:' + l.id, d: `M${x} ${y0 - 24}V${y1}`}, g);
      l.touches.forEach(t => { const a = pos.get(l.id + ':' + t.from), b = pos.get(keyOf(l.target, t.node)); if (b) sv('path', {class: `reach s-${l.stance} dimmable`, 'data-st': `${l.id}>${t.from}`, d: `M${a.x} ${a.y}L${b.x} ${b.y}`}, g); });
      l.nodes.forEach(n => {
        const q = pos.get(l.id + ':' + n.id), p = FC.pill(n, l, {key: l.id + ':' + n.id, ctr: true, cls: fresh.trim(), style: `left:${q.x}px;top:${q.y}px`});
        p.addEventListener('click', () => inspect(p, {cid: l.id, node: n}));
        world.append(p);
      });
      const tag = el('button', {class: 'tagl hue' + fresh, style: `${hueStyle(l)};left:${x}px;top:${y0 - 34}px`, 'data-pop': true, 'data-y0': y0 - 34, 'data-y1': y1 - 34, 'data-ys': ys.join(' '), html: glyph(l.stance),
        onclick: () => Pop.open(tag, () => FC.layerView(l))}, el('span', {}, l.title));
      world.append(tag);
    });
    lastL = lset;

    heads.replaceChildren(...CHAINS.map(c => {
      const h = el('button', {class: 'colhead hue' + (chainOn[c.id] ? '' : ' off'), style: hueStyle(c), 'data-x': CX[c.id] - 120, 'data-w': 240, 'data-drop': chainOn[c.id] ? c.id : null, 'data-pop': true,
        onclick: () => Pop.open(h, () => FC.chainView(c))}, el('b', {html: glyph('chain')}, c.title), el('span', {}, c.claim));
      return h;
    }));
    const vis = new Set([...CHAINS.filter(c => chainOn[c.id]).flatMap(c => c.nodes.map(n => n.on)), ...ls.flatMap(l => l.nodes.map(n => n.on))]);
    rail.replaceChildren(...L.planes.flatMap(p => {
      const i = DAYS.findIndex(d => d.on === p.on), d = DAYS[i];
      if (!p.week) return vis.has(p.on) ? [el('div', {class: 'rl', 'data-y': p.mid}, fmt.day(p.on))] : [];
      return [el('button', {class: 'rl wk' + (i === day ? ' now' : ''), 'data-y': p.top + 2, 'data-b': p.top + p.h, onclick: () => setDay(i)}, el('b', {}, `${fmt.wd(p.on)} ${fmt.day(p.on)}`),
        i === day ? [el('span', {}, `${d.arrived} arrived`), el('span', {}, `${d.repeats} repeats`), el('span', {}, `${d.arrived - d.repeats - d.kept} off topic`), el('span', {class: 'k'}, `${d.kept} kept`), FC.kindCounts(FC.itemsOf(p.on))]
          : el('span', {}, `${d.arrived} arrived, ${d.kept} kept`))];
    }));
    drawTails();
    onView(pz.v);
    paintFocus();

    /* whatever changed place glides there; the lines follow once it has landed */
    let moved = false;
    if (anim && !reduce.matches) world.querySelectorAll('.pill[data-node]').forEach(p => {
      const a = prev.get(p.dataset.node), b = pos.get(p.dataset.node);
      if (!a || (a.x === b.x && a.y === b.y)) return;
      moved = true;
      p.animate([{translate: `${a.x - b.x}px ${a.y - b.y}px`}, {translate: '0 0'}], {duration: 460, easing: 'cubic-bezier(.77,0,.175,1)'});
    });
    if (moved) lines.animate([{opacity: 0}, {opacity: 0, offset: .45}, {opacity: 1}], {duration: 620});
  }

  /* the lake itself: a faint dot for each thing that arrived and was let go; repeats of other things sit in clumps */
  function drawDots(g) {
    DAYS.forEach((d, di) => {
      const p = L.plane(d.on), r = rng(di * 977 + 13), y0 = p.top + 7, h = p.h - 14;
      const tails = FC.itemsOf(d.on).reduce((s, i) => s + (i.more || 0), 0);
      for (let i = d.arrived - d.repeats - d.kept; i > 0; i--) sv('circle', {class: 'dot', cx: 30 + r() * (XW - 60), cy: y0 + r() * h, r: 2.4}, g);
      for (let left = d.repeats - tails; left > 0;) {
        const n = Math.min(left, 2 + Math.floor(r() * 3)), cx = 40 + r() * (XW - 100), cy = y0 + r() * h;
        for (let j = 0; j < n; j++) sv('circle', {class: 'dot rep', cx: cx + j * 6.5, cy, r: 2.2}, g);
        left -= n;
      }
    });
  }
  /* repeats of a kept item are folded in beside it, on the side away from its chain */
  function drawTails() {
    tailG.replaceChildren();
    if (!lake) return;
    ITEMS.forEach(it => {
      const p = world.querySelector(`[data-node="${it.id}"]`), q = pos.get(it.id);
      if (!it.more || !kindOn[it.kind]) return;
      const w = p.offsetWidth, rows = Math.ceil(it.more / 7);
      for (let j = 0; j < it.more; j++) sv('circle', {class: 'dot rep', cx: q.x + q.side * (w / 2 + 9 + (j % 7) * 6.5), cy: q.y + (Math.floor(j / 7) - (rows - 1) / 2) * 6.5, r: 2.2}, tailG);
    });
  }

  function onView(v) {
    const ph = phone.matches, f = v.k < .58;
    if (!pinFar && f !== far) { far = f; document.body.classList.toggle('far', f); if (L) return draw(true); }   // from far off the open day closes and chips become marks
    heads.querySelectorAll('.colhead').forEach(h => {
      const w = +h.dataset.w * v.k;
      h.style.left = +h.dataset.x * v.k + v.x + 'px'; h.style.width = Math.max(w, 110) + 'px';
      h.classList.toggle('narrow', w < 170);
    });
    const top = ph ? 166 : 136, H = innerHeight;
    rail.querySelectorAll('.rl').forEach(r => {
      let y = +r.dataset.y * v.k + v.y;
      if (r.classList.contains('now')) y = Math.max(y, Math.min(top, +r.dataset.b * v.k + v.y - 150));   // the open day's count stays in view while its band does
      r.style.top = y + 'px';
      r.classList.toggle('gone', y < top - 1 || y > H - (ph ? 130 : 112));
    });
    /* a public chain's name rides the top edge for as long as its strand is on screen */
    world.querySelectorAll('.tagl').forEach(t => {
      let y = clamp((top + 34 - v.y) / v.k, +t.dataset.y0, Math.max(+t.dataset.y0, +t.dataset.y1));
      t.dataset.ys.split(' ').forEach(n => { if (Math.abs(n - y) < 25) y = n - 27; });   // it steps over its own nodes rather than covering them
      t.style.top = y + 'px';
    });
  }

  /* looking at one thing quiets the rest and lights what it is joined to */
  function inspect(anchor, t) { Pop.open(anchor, () => t.item ? FC.itemView(t.item, t.cid) : FC.nodeView(t.cid, t.node), lit => { focusT = lit ? t : null; paintFocus(); }); }
  function paintFocus() {
    world.querySelectorAll('.lit,.sel').forEach(e => e.classList.remove('lit', 'sel'));
    world.classList.toggle('focusing', !!focusT);
    if (!focusT) return;
    const lit = (s, sel) => world.querySelectorAll(s).forEach(e => e.classList.add('lit', ...(sel ? ['sel'] : [])));
    const node = (cid, id, sel) => { const k = keyOf(cid, id); lit(`[data-node="${k}"]`, sel); lit(`[data-st="${k}"]`); lit(`[data-st="${id}@${cid}"]`); };
    const bears = id => LAYERS.forEach(l => l.touches.forEach(t => { if (l.target === 'ps' && t.node === id) { node(l.id, t.from); lit(`[data-st="${l.id}>${t.from}"]`); lit(`[data-st="ly:${l.id}"]`); } }));
    if (focusT.item) {
      const it = focusT.item;
      lit(`[data-node="${it.id}"]`, true);
      it.fits.forEach(f => { lit(`[data-st="${it.id}@${f.chain}"]`); node(f.chain, f.to); });
      return bears(it.id);
    }
    const {cid, node: n} = focusT;
    node(cid, n.id, true);
    if (CH[cid]) { FC.linksOf(cid).forEach(l => { if (l.from === n.id) node(cid, l.to); if (l.to === n.id) node(cid, l.from); }); return bears(n.id); }
    lit(`[data-st="ly:${cid}"]`); lit(`[data-node^="${cid}:"]`);
    LY[cid].touches.forEach(t => { if (t.from === n.id) { lit(`[data-st="${cid}>${t.from}"]`); node(LY[cid].target, t.node); } });
  }

  /* ---- the stack of layers ---- */
  function change(fn) {
    const was = spread;
    fn(); Pop.close(); draw(true); drawStrip(); drawPanel();
    if (was !== spread) spread ? showPublic() : home(true);
  }
  function drawStrip() {
    const n = shown().length;
    const sw = (label, v, fn, c) => el('button', {class: 'lchip' + (c ? ' hue' : ''), style: c ? hueStyle(c) : null, role: 'switch', 'aria-checked': String(v), onclick: fn}, el('i'), label);
    strip.replaceChildren(sw('Lake', lake, () => change(() => lake = !lake)),
      ...CHAINS.map(c => sw(c.title, chainOn[c.id], () => change(() => chainOn[c.id] = !chainOn[c.id]), c)), el('span', {class: 'sep'}),
      el('button', {class: 'lchip pub' + (n ? ' has' : ''), 'aria-expanded': String(panelOpen), onclick: () => change(() => {
        panelOpen = !panelOpen;
        if (panelOpen && !shown().length) { chainOn.ps = true; LAYERS.forEach(l => on.add(l.id)); }
      })}, el('i'), 'Public', el('small', {}, `${n} of ${LAYERS.length}`)));
  }
  function drawPanel() {
    panel.hidden = !panelOpen;
    if (!panelOpen) return;
    const now = new Set(shown().map(l => l.id)), all = v => change(() => { LAYERS.forEach(l => v ? on.add(l.id) : on.delete(l.id)); if (v) chainOn.ps = true; });
    const flip = l => change(() => { if (now.has(l.id)) return on.delete(l.id); chainOn.ps = true; on.add(l.id); if (LY[l.target]) on.add(l.target); });
    const let_go = DAYS.reduce((s, d) => s + d.arrived - d.kept, 0);
    panel.replaceChildren(
      el('div', {class: 'panel-h'}, el('h2', {}, 'Layers', el('small', {}, `${now.size} of ${LAYERS.length}`)),
        el('div', {class: 'seg'}, el('button', {onclick: () => all(true)}, 'All'), el('button', {onclick: () => all(false)}, 'None')),
        el('button', {class: 'xb', 'aria-label': 'Close', html: glyph('x'), onclick: () => change(() => panelOpen = false)})),
      ...FC.layerRows('ps', now, flip),
      el('div', {class: 'grp-t cap'}, el('span', {}, 'Lake')),
      el('button', {class: 'row', role: 'switch', 'aria-checked': String(lake), onclick: () => change(() => lake = !lake)},
        el('span', {class: 'tx'}, el('b', {}, 'Arrived'), el('i', {}, `${let_go} let go, each a dot`)), el('span', {class: 'sw'})),
      el('div', {class: 'kindsw'}, ['fact', 'signal', 'hype'].map(k => el('button', {class: 'kchip', role: 'switch', 'aria-checked': String(kindOn[k]), 'aria-label': KINDS[k], html: glyph(k),
        onclick: () => change(() => kindOn[k] = !kindOn[k])}, KINDS[k], el('b', {class: 'num'}, ITEMS.filter(i => i.kind === k).length)))),
      el('div', {class: 'grp-t cap'}, el('span', {}, 'Beneath')),
      el('button', {class: 'row agentrow', onclick: () => ui.go('steer')}, el('span', {class: 'tx'}, el('b', {}, 'Agent'), el('i', {class: 'wrap'}, 'Priors and notes. Never on this canvas.'))),
      el('p', {class: 'note'}, 'A chain attached by someone else keeps its own colour. Solid lines support, broken lines dispute, dotted lines do neither. Dots in a row beside a chip are repeats of it.'));
  }

  /* ---- where the canvas looks ---- */
  const yFor = (p, k) => { const H = stage.clientHeight, ph = phone.matches; return Math.max(H - (ph ? 132 : 84) - (p.top + p.h) * k, (ph ? 170 : 140) - p.top * k); };
  const room = () => stage.clientWidth - (panelOpen && !phone.matches ? 300 : 12);
  function home(glide) {
    const ph = phone.matches, x0 = CX.ps - (ph ? 258 : spread ? 720 : 360), x1 = ph ? CX.ps + 252 : spread ? CX.ps + 620 : CX.ss + 272;
    const k = clamp(room() / (x1 - x0), .3, .9);
    pz.to({k, x: 6 - x0 * k, y: yFor(L.plane(DAYS[day].on), k)}, glide);
  }
  function showPublic() {
    if (phone.matches) return;
    const k = clamp(room() / 1340, .3, .9);
    pz.to({k, x: 6 - (CX.ps - 720) * k, y: stage.clientHeight * .6 - L.plane(DAYS[0].on).top * k});
  }
  function fitAll() {
    if (!far) { pinFar = far = true; document.body.classList.add('far'); draw(true); pinFar = false; }   // measure the week as it will be seen from far off
    const p = L.plane(DAYS[0].on), ph = phone.matches, x0 = CX.ps - (spread ? 720 : 360);
    pz.fit({x: x0, y: p.top - 10, w: CX.ss + 256 - x0, h: L.height - p.top + 10}, true, {pad: {t: ph ? 176 : 140, b: ph ? 126 : 70, l: 6, r: panelOpen && !ph ? 300 : 6}});
  }
  function setDay(i) {
    day = clamp(i, 0, DAYS.length - 1);
    tools.set(day); Pop.close(); draw(true);
    pz.to({y: yFor(L.plane(DAYS[day].on), pz.v.k)});
  }

  Store.on(ev => {
    draw(true); drawStrip(); drawPanel();
    if (ev.type !== 'place' || reduce.matches) return;
    /* the chip takes its chain's colour and its line is drawn to the Spine */
    const p = world.querySelector(`[data-node="${ev.item.id}"]`), ln = lines.querySelector(`path.link[data-st="${ev.item.id}@${ev.fit.chain}"]`);
    if (p) p.animate([{scale: .94, opacity: .5}, {scale: 1, opacity: 1}], {duration: 420, easing: EASE});
    if (ln) { const len = ln.getTotalLength(); ln.animate([{strokeDasharray: `0 ${len}`}, {strokeDasharray: `${len} 0`}], {duration: 560, easing: EASE}); }
  });

  const ui = FC.bar({name: 'Open Lake', tabs: [{id: 'lake', label: 'Lake'}, {id: 'steer', label: 'Steer'}],
    onTab: id => { steer.el.hidden = id !== 'steer'; if (id !== 'steer') { draw(); home(false); } }});
  const start = () => { draw(); drawStrip(); drawPanel(); tools.set(day); ui.go(ui.now || 'lake'); };
  phone.addEventListener('change', start);
  addEventListener('resize', () => { if (ui.now !== 'steer') home(false); Pop.place(); });
  start();
  FC.entered(world);
})();
