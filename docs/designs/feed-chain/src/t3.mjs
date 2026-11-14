export default async ({open, check}) => {
  let p = await open('concept-3.html');
  await p.shot('c3-feed');
  // inspect an item
  await p.click('[data-item="i23"]');
  check(await p.ev('document.querySelector(".pop.show .ins-t").textContent') === 'Shelf prices up 0.9%', 'c3 item inspector opens');
  await p.shot('c3-item');
  await p.key('Escape');
  // place by drag: a held card onto its chain in the dock, picture mid-way
  const before = await p.ev('document.querySelector(".agent small").textContent');
  const a = await p.at('[data-item="i24"]'), t = await p.at('.tile[data-drop="ps"]');
  await p.drag(a, [t[0] - 60, t[1] - 120], {hold: true, steps: 14});
  await p.shot('c3-placing');
  await p.drop('.tile[data-drop="ps"]');
  await p.sleep(900);
  const after = await p.ev('document.querySelector(".agent small").textContent');
  check(before !== after, `c3 drag places: ${before} -> ${after}`);
  check(await p.ev('FC.Store.itemState(FC.IT.i24)') === 'placed', 'c3 dragged card is placed');
  // place with the button on a card
  await p.click('[data-item="i26"] .place', 900);
  check(await p.ev('FC.Store.itemState(FC.IT.i26)') === 'placed', 'c3 Place on a card places');
  // a loose card onto a chain it had no fit with
  await p.drag('[data-item="i30"]', '.tile[data-drop="rc"]');
  await p.sleep(900);
  check(await p.ev('FC.IT.i30.fits.length === 1 && FC.IT.i30.fits[0].chain === "rc"'), 'c3 loose card placed by hand');
  await p.shot('c3-placed');
  // fold the day away, then open it again
  const n0 = await p.ev('document.querySelectorAll(".slot:not(.folded)").length');
  await p.click('.status .btn', 1600);
  const n1 = await p.ev('document.querySelectorAll(".slot:not(.folded)").length');
  check(n1 < n0 && n1 > 0, `c3 fold puts placed cards away: ${n0} -> ${n1}`);
  await p.shot('c3-folded');
  await p.click('.status .btn', 800);
  check(await p.ev('document.querySelectorAll(".slot:not(.folded)").length') === n0, 'c3 unfold brings them back');
  // step through days: by the strip, then by the tools
  await p.click('.dayb:nth-child(3)', 500);
  check(await p.ev('document.querySelector(".mast h2").textContent') === 'Friday 5 December', 'c3 day strip steps');
  check(await p.ev('document.querySelectorAll(".slot.folded").length') > 0, 'c3 a past day starts folded');
  await p.click('.tools [aria-label="Later day"]', 500);
  check(await p.ev('document.querySelector(".tools .now").textContent') === 'Sat 6 Dec', 'c3 tools step a day');
  // what fits no chain
  await p.click('.tile.loose', 400);
  check(await p.ev('document.querySelectorAll(".pop.show .ins-b .row").length') >= 3, 'c3 loose list opens');
  await p.shot('c3-loose');
  await p.key('Escape');
  await p.click('.dayb:nth-child(7)', 400);
  // open a chain
  await p.click('.tile[data-drop="ps"]', 1300);
  check(await p.ev('document.body.dataset.view') === 'chains' && await p.ev('document.querySelectorAll(".cut").length') === 8, 'c3 chain opens with eight attached chains');
  await p.shot('c3-layers');
  const v0 = await p.ev('document.querySelector(".world").style.transform');
  await p.drag([620, 520], [560, 470]);
  const v1 = await p.ev('document.querySelector(".world").style.transform');
  check(v0 !== v1, 'c3 drag pans');
  await p.wheel([600, 500], -200);
  check(v1 !== await p.ev('document.querySelector(".world").style.transform'), 'c3 wheel zooms');
  await p.click('.tools .fitb', 800);
  await p.click('[data-node="n8"]');
  check(await p.ev('document.querySelectorAll(".pop.show .ins-b .row").length') >= 3, 'c3 node shows the chains bearing on it');
  await p.shot('c3-node');
  await p.key('Escape');
  await p.click('.cut', 400);
  check(await p.ev('!!document.querySelector(".pop.show .ins-list")'), 'c3 an attached chain opens from its card');
  await p.key('Escape');
  await p.click('.panel .row[role=switch]', 700);
  check(await p.ev('document.querySelectorAll(".cut").length') === 6, 'c3 layer off removes it and the one attached to it');
  await p.click('.panel .seg button:nth-child(2)', 900);
  check(await p.ev('document.querySelectorAll(".cut").length') === 0, 'c3 none clears the layers');
  await p.click('.panel .seg button:nth-child(1)', 900);
  // another chain, then back to a day's edition from its date
  await p.click('.tile[data-drop="rc"]', 1000);
  await p.shot('c3-chain-two');
  await p.click('.when.wk[data-day="4"]', 600);
  check(await p.ev('document.body.dataset.view') === 'edition' && await p.ev('document.querySelector(".mast h2").textContent') === 'Sunday 7 December', 'c3 a date leads back to that edition');
  await p.click('.bar [data-tab="steer"]', 500);
  await p.shot('c3-steer');
  check(await p.ev('String(getSelection())') === '', 'c3 dragging selects no text');
  check(p.errors.length === 0, 'c3 no errors ' + p.errors.join(' | '));
  await p.close();
};
