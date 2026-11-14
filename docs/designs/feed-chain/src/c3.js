/* Folded Edition: the feed is a daily page; placing and folding send it down into the chains. */
(() => {
  'use strict';
  const {el, sv, CH, LY, IT, Store, Pop, fmt, hueStyle, glyph, phone, reduce, clamp} = FC;
  const OX = 900, S = 150, EASE = 'cubic-bezier(.23,1,.32,1)';
  const on = new Set(LAYERS.map(l => l.id)), folded = new Set(DAYS.slice(0, -1).map(d => d.on));
  let day = DAYS.length - 1, cid = 'ps', L = null, pos = new Map(), focusT = null, ext = null, seen = '';

  const page = el('section', {class: 'view edition'}), stage = el('div', {class: 'stage'}), world = el('div', {class: 'world'}), lines = sv('svg', {class: 'lines'});
  const dock = el('nav', {class: 'dock card', 'aria-label': 'Chains'}), panel = el('aside', {class: 'panel card', hidden: true}), chead = el('button', {class: 'chead hue', 'data-pop': true});
  stage.append(world);
  const pz = FC.panzoom(stage, world, {min: .25, max: 2, onDrag: Pop.close});
  const tools = FC.tools({pz, onFit: () => frame(true), onDay: d => setDay(day + d)});
  const steer = FC.steer('Steer', 'Topics decide what goes into each edition. Priors decide what your agent keeps and where it places it. The site holds the first; only your agent holds the second.');
  document.body.append(page, stage, chead, panel, dock, tools.el, steer.el);

  const placedOn = it => it.fits.filter(f => Store.stateOf(it, f) === 'placed');
  const tileOf = id => dock.querySelector(`[data-drop="${id}"]`);

  /* ---- the edition: one day of the lake, sorted ---- */
  function drawEdition(how = {}) {
    const d = DAYS[day], items = FC.itemsOf(d.on), shut = folded.has(d.on), n = {placed: 0, held: 0, loose: 0}, top = page.scrollTop;
    items.forEach(it => n[Store.itemState(it)]++);
    const slot = it => {
      const card = FC.card(it), has = Store.itemState(it) === 'placed', away = shut && has;
      const goes = away && (how.fold || how.placed === it.id), comes = how.unfold && has;   // about to fold away; about to open again
      FC.draggable(card, id => Store.place(it, id));
      return el('div', {class: 'slot' + ((away && !goes) || comes ? ' folded' : '') + (goes || comes ? ' moving' : ''), 'data-slot': it.id}, el('div', {class: 'slot-in'}, card));
    };
    const stat = (v, label, cls) => el('div', {class: 'stat ' + (cls || '')}, el('b', {class: 'num'}, v), el('span', {class: 'cap'}, label));
    page.replaceChildren(el('div', {class: 'in'},
      el('div', {class: 'days', role: 'tablist', 'aria-label': 'Days'}, DAYS.map((x, i) => el('button', {class: 'dayb', role: 'tab', 'aria-selected': String(i === day), 'aria-label': fmt.long(x.on), onclick: () => setDay(i)},
        el('span', {class: 'bar2'}, el('i', {style: `height:${x.arrived / 96 * 100}%`}, el('i', {style: `height:${x.kept / x.arrived * 100}%`}))), el('b', {}, fmt.wd(x.on)), el('span', {}, fmt.day(x.on))))),
      el('header', {class: 'mast'}, el('div', {}, el('p', {class: 'cap'}, 'Edition'), el('h2', {}, fmt.long(d.on))),
        el('div', {class: 'stats'}, stat(d.arrived, 'Arrived'), stat(d.repeats, 'Repeats'), stat(d.arrived - d.repeats - d.kept, 'Off topic'), stat(d.kept, 'Kept', 'kept'))),
      el('div', {class: 'funnel'}, el('span', {class: 'fbar', title: 'Repeats, off topic, kept'},
        el('i', {class: 'f-rep', style: `flex:${d.repeats}`}), el('i', {class: 'f-off', style: `flex:${d.arrived - d.repeats - d.kept}`}), el('i', {class: 'f-kept', style: `flex:${d.kept}`}))),
      el('div', {class: 'status'}, el('span', {}, el('b', {class: 'num'}, n.placed), shut ? ' folded into chains' : ' placed'), el('span', {}, el('b', {class: 'num'}, n.held), ' held for you'), el('span', {}, el('b', {class: 'num'}, n.loose), ' loose'),
        n.placed ? FC.btn(shut ? 'Unfold' : 'Fold', () => { shut ? folded.delete(d.on) : folded.add(d.on); drawEdition(shut ? {unfold: true} : {fold: true}); }) : null),
      el('div', {class: 'cols'}, ['fact', 'signal', 'hype'].map(k => {
        const its = items.filter(i => i.kind === k), left = its.filter(i => !(shut && Store.itemState(i) === 'placed'));
        return el('section', {class: 'col'}, el('h3', {class: 'colh', html: glyph(k)}, KINDS[k], el('span', {class: 'num'}, shut && left.length !== its.length ? `${left.length} of ${its.length}` : its.length)),
          its.map(slot), !its.length ? el('p', {class: 'empty'}, 'None today') : !left.length ? el('p', {class: 'empty'}, 'All placed') : null);
      }))));
    page.scrollTop = top;
    const moving = [...page.querySelectorAll('.slot.moving')];
    if (how.unfold) return requestAnimationFrame(() => requestAnimationFrame(() => moving.forEach(s => s.classList.remove('folded'))));
    /* each card that has a place goes down into its chain, one after another */
    moving.forEach((s, i) => setTimeout(() => {
      const it = IT[s.dataset.slot], t = tileOf(how.chain || placedOn(it)[0].chain), r = s.getBoundingClientRect();
      if (s.isConnected && r.width) { FC.fly(s.querySelector('.item'), how.from || r, t.getBoundingClientRect(), 520); pulse(t); }
      s.classList.add('folded');
    }, reduce.matches ? 0 : 40 + i * 110));
    if (how.placed && !shut && how.from) { const t = tileOf(how.chain); FC.fly(page.querySelector(`[data-item="${how.placed}"]`), how.from, t.getBoundingClientRect(), 520); pulse(t); }
  }
  const pulse = t => { if (!reduce.matches) t.animate([{scale: 1}, {scale: 1.035, offset: .7}, {scale: 1}], {duration: 620, easing: EASE}); };

  /* ---- the dock: every chain, and what fits none ---- */
  function drawDock() {
    const today = DAYS[day].on, loose = ITEMS.filter(it => Store.itemState(it) === 'loose');
    const lt = el('button', {class: 'tile loose', 'data-pop': true, onclick: () => Pop.open(lt, () => looseView(loose))}, el('b', {}, 'Loose', el('small', {class: 'num'}, loose.length)), el('span', {class: 'beads'}, loose.map(() => el('i', {class: 'held'}))));
    dock.replaceChildren(...CHAINS.map(c => {
      const ns = FC.nodesOf(c.id), add = ns.filter(n => n.item && !n.held && n.on === today).length;
      return el('button', {class: 'tile hue', style: hueStyle(c), 'data-drop': c.id, 'aria-pressed': String(ui.now === 'chains' && cid === c.id), onclick: () => { cid = c.id; ui.go('chains'); }},
        el('b', {html: glyph('chain')}, c.title, add ? el('small', {class: 'num'}, `+${add}`, el('i', {}, ' today')) : null),
        el('span', {class: 'beads'}, ns.map(n => el('i', {class: (n.held ? 'held' : n.item ? 'new' : '') + (n.on === today ? ' today' : '')}))));
    }), lt);
  }
  const looseView = loose => el('div', {class: 'ins'},
    el('div', {class: 'ins-h'}, el('span', {class: 'cap'}, 'Loose'), el('span', {}, `${loose.length} this week`), el('span', {class: 'sp'}), FC.xBtn()),
    el('div', {class: 'ins-b', style: 'border:0;margin-top:4px'},
      loose.map(it => el('button', {class: 'row', 'data-pop': true, onclick: () => { Pop.close(); ui.go('edition'); setDay(DAYS.findIndex(d => d.on === it.on)); }},
        el('span', {class: 'g', html: glyph(it.kind)}), el('span', {class: 'tx'}, el('b', {}, it.title), el('i', {}, `${fmt.wd(it.on)} ${fmt.day(it.on)} · ${it.source}`)))),
      el('p', {class: 'none'}, 'These fit no chain yet. Your agent keeps them in case one grows around them.')));

  /* ---- one chain, opened: its Spine, what hangs from it, and the public chains attached to it as cards beside it ---- */
  function drawChain() {
    const c = CH[cid], ns = FC.nodesOf(cid), ls = FC.linksOf(cid), x = OX, fresh = seen !== cid, ph = phone.matches;
    /* on a phone there is no room beside the chain, so each date sits on the line above its day */
    const at = p => `left:${ph ? x - 281 : x - 366}px;top:${ph ? p.top - 5 : p.mid}px`;
    seen = cid; pos = new Map();
    L = FC.layout(ns.map(n => ({key: n.id, on: n.on, at: n.at || '', col: 'c'})), {solo: true, pitchOld: 40, pitchWeek: 40, head: 0, gapOld: 10, gapWeek: 10, top: 30});
    const H = L.height + 40;
    world.style.width = OX * 2 + 'px'; world.style.height = H + 'px';
    lines.setAttribute('width', OX * 2); lines.setAttribute('height', H);
    lines.replaceChildren(); world.replaceChildren(lines);
    L.planes.forEach(p => {
      const i = DAYS.findIndex(d => d.on === p.on);
      if (!p.week) return world.append(el('div', {class: 'when', style: at(p)}, fmt.day(p.on)));
      sv('path', {class: 'plane-l', d: `M${x - 366} ${p.top - 5}H${x + 290}`}, lines);
      world.append(el('button', {class: 'when wk' + (i === day ? ' now' : ''), 'data-day': i, 'aria-label': `Edition of ${fmt.long(p.on)}`, style: at(p),
        onclick: () => { ui.go('edition'); setDay(i); }}, el('b', {}, fmt.wd(p.on)), ' ' + fmt.day(p.on)));
    });
    const g = sv('g', {class: 'hue', style: hueStyle(c)}, lines), sp = ns.filter(n => n.spine).map(n => L.y.get(n.id));
    FC.spine(g, x, sp, ns.map(n => L.y.get(n.id)));
    ns.forEach((n, i) => {
      const y = L.y.get(n.id), l = n.fit || ls.find(l => l.from === n.id && l.rel !== 'led_to'), rel = l ? l.rel : 'related', nx = n.spine ? x : x + (rel === 'contradicts' ? -S : S);
      if (!n.spine) FC.stub(g, rel, nx, x, y, n.id, n.held);
      pos.set(n.id, {x: nx, y});
      const p = FC.pill(n, c, {key: n.id, ctr: true, cls: fresh ? 'enter' : '', tail: FC.bearBadge(cid, n.id, on), style: `left:${nx}px;top:${y}px;--i:${i}`});
      p.addEventListener('click', () => inspect(p, n));
      world.append(p);
    });

    /* attached chains: supporters to the right, disputers to the left, each joined to the nodes it bears on; a chain attached to one of them sits under it */
    const cuts = LAYERS.filter(l => on.has(l.id) && l.target === cid).map(l => {
      const ys = l.touches.map(t => pos.get(t.node)).filter(Boolean).map(q => q.y);
      return ys.length ? {l, side: l.stance === 'disputes' ? -1 : 1, y: ys.reduce((a, b) => a + b, 0) / ys.length} : null;
    }).filter(Boolean).sort((a, b) => a.y - b.y);
    const all = cuts.flatMap(t => [t, ...FC.attached(t.l.id).filter(k => on.has(k.id)).map(k => ({l: k, parent: t, side: t.side}))]);
    [-1, 1].forEach(s => { let last = -1e9; all.filter(t => t.side === s).forEach(t => { t.y = Math.max(t.parent ? t.parent.y + 86 : t.y, last + (t.parent ? 86 : 96)); last = t.y; }); });
    all.forEach((t, i) => {
      const l = t.l, tx = x + t.side * (t.parent ? 492 : 470), edge = tx - t.side * (t.parent ? 84 : 92), gl = sv('g', {class: 'hue', style: hueStyle(l)}, lines);
      if (t.parent) sv('path', {class: `reach s-${l.stance} dimmable`, 'data-ly': l.id, d: `M${x + t.side * 391} ${t.parent.y + 41}V${t.y}H${edge}`}, gl);
      else l.touches.map(tt => pos.get(tt.node)).filter(Boolean).forEach(q => { const m = (edge + q.x) / 2; sv('path', {class: `reach s-${l.stance} dimmable`, 'data-ly': l.id, d: `M${edge} ${t.y}C${m} ${t.y} ${m} ${q.y} ${q.x} ${q.y}`}, gl); });
      const b = el('button', {class: `cut hue s-${l.stance}` + (t.parent ? ' sub' : '') + (fresh ? ' rise' : ''), 'data-pop': true, 'data-ly': l.id, style: `${hueStyle(l)};left:${tx}px;top:${t.y}px;--i:${i}`,
        onclick: () => Pop.open(b, () => FC.layerView(l))}, el('b', {html: glyph(l.stance)}, l.title),
        el('span', {class: 'who'}, t.parent ? `${FC.STANCE[l.stance]} ${t.parent.l.title} · ${l.author}` : `${FC.STANCE[l.stance]} · ${l.author}`), el('span', {class: 'claim'}, l.claim));
      world.append(b);
    });
    const has = s => all.some(t => t.side === s);
    ext = {x0: x - (has(-1) ? 590 : 380), x1: x + (has(1) ? 590 : 300)};
    chead.style.cssText = hueStyle(c);
    chead.replaceChildren(el('b', {html: glyph('chain')}, c.title, el('small', {}, c.open ? 'Public' : 'Private')), el('span', {}, c.claim));
    chead.onclick = () => Pop.open(chead, () => FC.chainView(c));
    paintFocus();
    if (fresh) FC.entered(world);
  }
  function drawPanel() {
    const all = LAYERS.filter(l => l.target === cid || (LY[l.target] && LY[l.target].target === cid));
    panel.hidden = !all.length;
    if (!all.length) return;
    const set = v => { all.forEach(l => v ? on.add(l.id) : on.delete(l.id)); drawChain(); drawPanel(); frame(true); };
    panel.replaceChildren(
      el('div', {class: 'panel-h', onclick: e => { if (phone.matches && !e.target.closest('button')) panel.classList.toggle('open'); }},
        el('h2', {}, 'Layers', el('small', {}, `${all.filter(l => on.has(l.id)).length} of ${all.length}`)),
        el('div', {class: 'seg'}, el('button', {onclick: () => set(true)}, 'All'), el('button', {onclick: () => set(false)}, 'None')), el('span', {class: 'chev', html: glyph('up')})),
      ...FC.layerRows(cid, on, l => { on.has(l.id) ? on.delete(l.id) : on.add(l.id); drawChain(); drawPanel(); }),
      el('p', {class: 'note'}, 'Each attached chain is a card beside this one, joined to the nodes it bears on. A solid edge and line supports; a broken one disputes.'));
  }
  function inspect(anchor, n) { Pop.open(anchor, () => FC.nodeView(cid, n), lit => { focusT = lit ? n : null; paintFocus(); }); }
  function paintFocus() {
    world.querySelectorAll('.lit,.sel').forEach(e => e.classList.remove('lit', 'sel'));
    world.classList.toggle('focusing', !!focusT);
    if (!focusT) return;
    const lit = (s, sel) => world.querySelectorAll(s).forEach(e => e.classList.add('lit', ...(sel ? ['sel'] : [])));
    const node = (id, sel) => { lit(`[data-node="${id}"]`, sel); lit(`[data-st="${id}"]`); };
    node(focusT.id, true);
    FC.linksOf(cid).forEach(l => { if (l.from === focusT.id) node(l.to); if (l.to === focusT.id) node(l.from); });
    FC.bearing(cid, focusT.id, on).forEach(l => lit(`[data-ly="${l.id}"]`));
  }
  function frame(glide) {
    const ph = phone.matches, H = stage.clientHeight, W = stage.clientWidth - (panel.hidden || ph ? 0 : 290);
    const x0 = ph ? OX - 285 : ext.x0, x1 = ph ? OX + 265 : ext.x1, k = clamp((W - 24) / (x1 - x0), .3, .95);
    const h = L.height * k, top = ph ? 204 : 150, bottom = H - (ph ? 190 : 116);
    /* a short chain sits under its heading; a long one is seen from its newest end */
    pz.to({k, x: 12 + (W - 24 - (x1 - x0) * k) / 2 - x0 * k, y: h <= bottom - top ? top : bottom - h}, glide);
  }

  function setDay(i) {
    day = clamp(i, 0, DAYS.length - 1);
    tools.set(day); Pop.close(); drawEdition(); drawDock();
    if (ui.now !== 'chains') return void (page.scrollTop = 0);
    world.querySelectorAll('.when.wk').forEach(w => w.classList.toggle('now', +w.dataset.day === day));
    pz.to({y: stage.clientHeight * .55 - L.plane(DAYS[day].on).mid * pz.v.k});
  }

  Store.on(ev => {
    const old = ev.type === 'place' && ui.now === 'edition' && page.querySelector(`[data-item="${ev.item.id}"]`);
    drawEdition(old ? {placed: ev.item.id, chain: ev.fit.chain, from: old.getBoundingClientRect()} : {});
    drawDock();
    if (ui.now !== 'chains') return;
    drawChain(); drawPanel();
    const p = ev.type === 'place' && !reduce.matches && world.querySelector(`[data-node="${ev.item.id}"]`);
    if (p) p.animate([{scale: .94, opacity: .5}, {scale: 1, opacity: 1}], {duration: 420, easing: EASE});
  });

  const TABS = [{id: 'edition', label: 'Edition'}, {id: 'chains', label: 'Chains'}, {id: 'steer', label: 'Steer'}];
  const ui = FC.bar({name: 'Folded Edition', tabs: TABS, onTab: id => {
    steer.el.hidden = id !== 'steer'; page.hidden = id !== 'edition';
    drawDock();
    if (id === 'chains') { seen = ''; drawChain(); drawPanel(); frame(false); }
  }});
  const start = () => { drawEdition(); tools.set(day); ui.go(ui.now || 'edition'); };
  phone.addEventListener('change', start);
  addEventListener('resize', () => { if (ui.now === 'chains') frame(false); Pop.place(); });
  start();
})();
