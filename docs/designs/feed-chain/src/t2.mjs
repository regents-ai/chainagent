export default async ({open, check}) => {
  let p = await open('concept-2.html');
  await p.shot('c2-feed');
  // inspect an item
  await p.click('[data-node="i23"]');
  check(await p.ev('document.querySelector(".pop.show .ins-t").textContent') === 'Shelf prices up 0.9%', 'c2 item inspector opens');
  check(await p.ev('document.querySelector(".world").classList.contains("focusing")'), 'c2 focus quiets the rest');
  await p.shot('c2-item');
  await p.key('Escape');
  // place by drag: a held chip onto the node it bears on
  const before = await p.ev('document.querySelector(".agent small").textContent');
  const a24 = await p.at('[data-node="i24"]'), a23 = await p.at('[data-node="i23"]');
  await p.drag(a24, [a23[0] + 70, a23[1] + 44], {hold: true, steps: 14});
  await p.shot('c2-placing');
  await p.drop('[data-node="i23"]');
  await p.sleep(700);
  const after = await p.ev('document.querySelector(".agent small").textContent');
  check(before !== after, `c2 drag places: ${before} -> ${after}`);
  check(await p.ev('!document.querySelector(\'[data-node="i24"]\').classList.contains("plain")'), 'c2 placed chip takes the chain colour');
  // a loose chip onto a chain it had no fit with
  await p.drag('[data-node="i30"]', '.colhead:nth-child(2)');
  check(await p.ev('FC.IT.i30.fits.length === 1 && FC.IT.i30.fits[0].chain === "rc"'), 'c2 loose chip placed by hand');
  await p.sleep(600);
  await p.shot('c2-placed');
  // pan, zoom, fit
  const v0 = await p.ev('document.querySelector(".world").style.transform');
  await p.drag([900, 300], [820, 360]);
  const v1 = await p.ev('document.querySelector(".world").style.transform');
  check(v0 !== v1, 'c2 drag pans');
  await p.wheel([700, 500], -200);
  check(v1 !== await p.ev('document.querySelector(".world").style.transform'), 'c2 wheel zooms');
  await p.click('.tools .fitb', 900);
  check(await p.ev('document.body.classList.contains("far")'), 'c2 far view shows marks');
  await p.shot('c2-week');
  // step a day back
  await p.click('.tools [aria-label="Earlier day"]', 900);
  check(await p.ev('document.querySelector(".tools .now").textContent') === 'Mon 8 Dec', 'c2 day steps back');
  await p.click('.tools [aria-label="Later day"]', 900);
  await p.click('.tools [aria-label="Zoom in"]', 300);
  // switch a chain off and on
  await p.click('.strip .lchip:nth-child(3)', 700);
  check(await p.ev('!document.querySelector(\'[data-node="rc:r1"]\') && document.querySelector(\'[data-node="i25"]\').classList.contains("plain")'), 'c2 chain off: its items are white again');
  await p.click('.strip .lchip:nth-child(3)', 700);
  // public layers
  await p.click('.lchip.pub', 1200);
  check(await p.ev('!document.querySelector(".panel").hidden && document.querySelectorAll(".strand").length') === 8, 'c2 eight public chains laid over');
  await p.shot('c2-layers');
  await p.click('[data-node="ps:n8"]');
  check(await p.ev('document.querySelectorAll(".pop.show .ins-b .row").length') >= 3, 'c2 node shows the chains bearing on it');
  await p.shot('c2-node');
  await p.key('Escape');
  await p.click('.panel .row[role=switch]', 700);
  check(await p.ev('document.querySelectorAll(".strand").length') === 6, 'c2 layer off removes it and the one attached to it');
  await p.click('.tagl', 400);
  check(await p.ev('!!document.querySelector(".pop.show .ins-list")'), 'c2 a public chain opens from its name');
  await p.key('Escape');
  await p.click('.panel .seg button:nth-child(2)', 900);
  check(await p.ev('document.querySelectorAll(".strand").length') === 0, 'c2 none clears the layers');
  await p.click('.panel .xb', 600);
  await p.click('.bar [data-tab="steer"]', 500);
  await p.shot('c2-steer');
  check(await p.ev('String(getSelection())') === '', 'c2 dragging selects no text');
  check(p.errors.length === 0, 'c2 no errors ' + p.errors.join(' | '));
  await p.close();
};
