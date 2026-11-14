export default async ({open, check}) => {
  let p = await open('concept-1.html');
  await p.shot('c1-feed');
  // inspect an item
  await p.click('[data-item="i23"]');
  check(await p.ev('document.querySelector(".pop.show .ins-t").textContent') === 'Shelf prices up 0.9%', 'item inspector opens');
  check(await p.ev('document.querySelector(".world").classList.contains("focusing")'), 'focus quiets the rest');
  await p.shot('c1-item');
  await p.key('Escape');
  // place by drag: Food up 1.6% onto Port strike, picture mid-way
  const before = await p.ev('document.querySelector(".agent small").textContent');
  const from = await p.at('[data-item="i24"]'), col = await p.at('.colhead.hue'), to = [col[0], from[1]];
  await p.drag(from, to, {hold: true, steps: 14});
  await p.shot('c1-placing');
  await p.drop(to);
  await p.sleep(700);
  const after = await p.ev('document.querySelector(".agent small").textContent');
  check(before !== after, `drag places: ${before} -> ${after}`);
  check(await p.ev('!document.querySelector(\'[data-node="ps:i24"]\').classList.contains("plain")'), 'placed pill takes the chain colour');
  // drag a loose item onto a chain it had no fit with
  await p.drag('[data-item="i30"]', [(await p.at('.colhead.hue:nth-of-type(2)'))[0], (await p.at('[data-item="i30"]'))[1]]);
  check(await p.ev('!!document.querySelector(\'[data-node="rc:i30"]\')'), 'loose item placed by hand');
  // pan and zoom
  const v0 = await p.ev('document.querySelector(".world").style.transform');
  await p.drag([900, 500], [800, 420]);
  const v1 = await p.ev('document.querySelector(".world").style.transform');
  check(v0 !== v1, 'drag pans');
  await p.wheel([700, 500], -300);
  const v2 = await p.ev('document.querySelector(".world").style.transform');
  check(v1 !== v2 && /scale\(1|scale\(0\.9|scale\(1\./.test(v2), 'wheel zooms ' + v2);
  await p.click('.tools .fitb');
  // step back a day
  await p.click('.tools [aria-label="Earlier day"]', 700);
  check(await p.ev('document.querySelector(".tools .now").textContent') === 'Mon 8 Dec', 'day steps back');
  await p.click('.tools [aria-label="Later day"]', 700);
  // open Port strike with its layers
  await p.click('.colhead[aria-pressed]', 900);
  check(await p.ev('!document.querySelector(".panel").hidden && document.querySelectorAll(".strand").length') === 8, 'eight strands drawn');
  await p.bring('[data-node="ps:n8"]', [null, 0.42]);
  await p.shot('c1-layers');
  await p.click('[data-node="ps:n8"]');
  await p.shot('c1-node');
  check(await p.ev('document.querySelectorAll(".pop.show .ins-b .row").length') >= 3, 'node shows the chains bearing on it');
  await p.key('Escape');
  await p.click('.panel .row[role=switch]');
  check(await p.ev('document.querySelectorAll(".strand").length') === 6, 'switching a layer off removes it and the one attached to it');
  await p.click('.panel .xb', 700);
  // steer
  await p.click('.bar [data-tab="steer"]', 500);
  await p.shot('c1-steer');
  await p.click('.zone .row[role=switch]:nth-of-type(3)', 100);
  check(await p.ev('String(getSelection())') === '', 'c1 dragging selects no text');
  check(p.errors.length === 0, 'c1 no errors ' + p.errors.join(' | '));
  await p.close();
};
