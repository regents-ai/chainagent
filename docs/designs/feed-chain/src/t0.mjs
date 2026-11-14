export default async ({open, check}) => {
  let p = await open('index.html');
  check(await p.ev('[...document.querySelectorAll("a.card")].map(a => a.getAttribute("href")).join()') === 'concept-1.html,concept-2.html,concept-3.html', 'index links the three');
  await p.shot('index');
  await p.click('a.card:nth-of-type(3)', 900);
  check(await p.ev('document.title') === 'Folded Edition', 'index opens a concept');
  await p.click('.bar .home', 600);
  check(await p.ev('document.title') === 'Feed chain', 'a concept leads back to the index');
  check(p.errors.length === 0, 'index no errors ' + p.errors.join(' | '));
  await p.close();
  p = await open('index.html', {w: 390, h: 844, phone: true, dark: true});
  check(!(await p.sideways()), 'index phone: no sideways scroll');
  await p.shot('index-phone-dark');
  await p.close();
};
