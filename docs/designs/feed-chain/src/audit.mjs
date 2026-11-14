// Collects every heading, label, tab and button text on each screen and flags any that run past two words or open with a question word.
const SEL = 'h1,h2,h3,h4,.cap,[data-tab],.seg button,.btn,.tools button,.tools .now,.lchip,.kchip,.tile b,.colhead b,.colh,dt,th,label,.place,.chip,.ins-h span,.zone h3,.zone h4,.grp,summary,.xb,.keyrow b,.sw-l b,.row b';
const grab = `[...document.querySelectorAll(${JSON.stringify(SEL)})].filter(e => e.offsetParent !== null).map(e => (e.childNodes.length && [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent).join(' ').trim()) || e.textContent.trim()).filter(Boolean)`;
export default async ({open, check}) => {
  const seen = new Map();
  const take = async (p, where) => (await p.ev(grab)).forEach(t => seen.has(t) || seen.set(t, where));
  for (const [n, steps] of [[1, ['[data-item="i23"]', '.colhead[aria-pressed]', '[data-node="ps:n8"]', '.tools button:last-child']], [2, ['[data-node="i23"]', '.lchip.pub', '[data-node="ps:n8"]', '.tools button:last-child']], [3, ['[data-item="i23"]', '.tile.loose', '.tile[data-drop="ps"]', '[data-node="n8"]', '.cut', '.tools button:last-child']]]) {
    const p = await open(`concept-${n}.html`);
    await take(p, `c${n}`);
    for (const s of steps) { await p.click(s, 700); await take(p, `c${n} ${s}`); await p.key('Escape'); await p.sleep(200); }
    await p.click('.bar [data-tab="steer"]', 500); await take(p, `c${n} steer`);
    check(p.errors.length === 0, `c${n} audit walk clean ` + p.errors.join(' | '));
    await p.close();
  }
  const data = new Set((await (async () => { const p = await open('concept-1.html'); const d = await p.ev('[...ITEMS.map(i => i.title), ...ITEMS.map(i => i.source), ...CHAINS.flatMap(c => [c.title, ...c.nodes.map(n => n.label)]), ...LAYERS.flatMap(l => [l.title, l.author, ...l.nodes.map(n => n.label)]), ...TOPICS.map(t => t.name || t), ...NOTES.map(n => n.title), ME.name]'); await p.close(); return d; })()));
  const long = [], asks = [];
  for (const [t, where] of seen) {
    if (data.has(t)) continue;
    if (/^(who|what|when|where|why|which|how)\b/i.test(t)) asks.push(`${t}  [${where}]`);
    if (t.split(/\s+/).length > 2) long.push(`${t}  [${where}]`);
  }
  console.log('LABELS\n' + [...seen.keys()].filter(t => !data.has(t)).join(' | '));
  console.log('\nLONGER THAN TWO WORDS\n' + long.join('\n'));
  check(asks.length === 0, 'no label opens with a question word ' + asks.join(' ; '));
};
