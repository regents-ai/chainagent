/* One sample, shared by all three concepts: one week of Mara Ellison's feed, her three chains,
   and the public chains other people attached to one of them. Today is Tuesday 9 December 2025. */
const ME = {name: 'Mara Ellison', feeds: 63};

/* The lake, one slice a day. arrived = repeats + off topic + kept. */
const DAYS = [
  {on: '2025-12-03', arrived: 71, repeats: 24, kept: 4},
  {on: '2025-12-04', arrived: 64, repeats: 19, kept: 4},
  {on: '2025-12-05', arrived: 83, repeats: 31, kept: 5},
  {on: '2025-12-06', arrived: 38, repeats: 9,  kept: 2},
  {on: '2025-12-07', arrived: 29, repeats: 6,  kept: 2},
  {on: '2025-12-08', arrived: 77, repeats: 26, kept: 5},
  {on: '2025-12-09', arrived: 96, repeats: 37, kept: 8}
];

const KINDS = {hype: 'Hype', fact: 'Fact', signal: 'Signal', point: 'Point', chain: 'Chain'};
const FORMS = {story: 'Story', data: 'Data', market: 'Market', post: 'Post', filing: 'Filing'};
const RELS = {led_to: 'Led to', supports: 'Supports', contradicts: 'Contradicts', related: 'Related'};

/* Her own chains as they stood before this week. Each argues for one sentence. */
const CHAINS = [
  { id: 'ps', title: 'Port strike', hue: 258, open: true, topic: 'Ports and prices',
    claim: 'The port strike caused the December price rise.',
    nodes: [
      {id: 'n1',  kind: 'fact',   on: '2025-10-14', spine: true, label: 'Contract talks collapse',   source: 'Harbor Workers Union statement'},
      {id: 'n2',  kind: 'fact',   on: '2025-10-21', spine: true, label: 'Dockworkers walk out',      source: 'Port Authority notice'},
      {id: 'n3',  kind: 'fact',   on: '2025-10-21',              label: 'Port gates closed',         source: 'Terminal operator bulletin'},
      {id: 'n4',  kind: 'fact',   on: '2025-10-28', spine: true, label: 'Ships queue offshore',      source: 'Coast Guard anchorage log'},
      {id: 'n5',  kind: 'chain',  on: '2025-11-04', spine: true, label: 'Freight rates double',      source: 'Freight rates · Sofia Marchetti · 6 nodes'},
      {id: 'n6',  kind: 'fact',   on: '2025-11-04',              label: 'Rail diversions fall short', source: 'Rail freight weekly'},
      {id: 'n7',  kind: 'fact',   on: '2025-11-11', spine: true, label: 'Importers pay surcharges',  source: 'Importers Association survey'},
      {id: 'n8',  kind: 'point',  on: '2025-11-18', spine: true, label: 'Retailers pass costs on',   source: 'Held up by two pieces of evidence'},
      {id: 'n9',  kind: 'signal', on: '2025-11-18',              label: 'Grocers warn of rises',     source: 'Grocers Federation letter'},
      {id: 'n10', kind: 'fact',   on: '2025-11-25',              label: 'Fuel costs eased',          source: 'Energy price bulletin'}
    ],
    links: [
      {from: 'n1', to: 'n2', rel: 'led_to'}, {from: 'n2', to: 'n4', rel: 'led_to'}, {from: 'n4', to: 'n5', rel: 'led_to'},
      {from: 'n5', to: 'n7', rel: 'led_to'}, {from: 'n7', to: 'n8', rel: 'led_to'},
      {from: 'n3', to: 'n2', rel: 'supports'}, {from: 'n6', to: 'n5', rel: 'supports'},
      {from: 'n9', to: 'n8', rel: 'supports'}, {from: 'n10', to: 'n8', rel: 'contradicts'}
    ] },
  { id: 'rc', title: 'Rate cut', hue: 150, open: false, topic: 'Interest rates',
    claim: 'The central bank will cut rates in January.',
    nodes: [
      {id: 'r1', kind: 'fact',   on: '2025-11-19', spine: true, label: 'Governor signals patience', source: 'Central bank speech'},
      {id: 'r2', kind: 'fact',   on: '2025-11-26', spine: true, label: 'Jobless rate rises to 4.6%', source: 'Labour force survey'},
      {id: 'r3', kind: 'signal', on: '2025-12-02',              label: 'Bond yields slide',          source: 'Government bond market'}
    ],
    links: [{from: 'r1', to: 'r2', rel: 'led_to'}, {from: 'r3', to: 'r2', rel: 'supports'}] },
  { id: 'ss', title: 'Solid state', hue: 305, open: false, topic: 'Batteries',
    claim: 'Solid-state cells will not reach cars before 2028.',
    nodes: [
      {id: 'b1', kind: 'fact', on: '2025-11-12', spine: true, label: 'Pilot line opens',            source: 'Cell maker press notice'},
      {id: 'b2', kind: 'fact', on: '2025-11-24', spine: true, label: 'Carmaker moves launch to 2028', source: 'Carmaker investor day'}
    ],
    links: [{from: 'b1', to: 'b2', rel: 'led_to'}] }
];

/* What her agent kept from the lake this week. fits says which chains an item bears on, how, and on which node;
   by: 'agent' means the agent placed it on its own, no by means it is held for her. No fits: it fits no chain yet. */
const ITEMS = [
  {id: 'i01', on: '2025-12-03', at: '07:10', kind: 'fact',   form: 'filing', source: 'Port Authority',      title: 'Port reopens after deal',
   why: 'Ends the walkout your chain begins with.', more: 6,
   fits: [{chain: 'ps', rel: 'related', to: 'n2', by: 'agent'}]},
  {id: 'i02', on: '2025-12-03', at: '09:40', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'January cut odds 41% → 47%',
   why: 'First close above 45% since October.',
   fits: [{chain: 'rc', rel: 'supports', to: 'r2', by: 'agent'}]},
  {id: 'i03', on: '2025-12-03', at: '13:05', kind: 'hype',   form: 'post',   source: 'Startup founder',     title: '‘In cars next year’',
   why: 'No production figure stands behind the claim.', more: 11,
   fits: [{chain: 'ss', rel: 'contradicts', to: 'b2'}]},
  {id: 'i04', on: '2025-12-03', at: '15:30', kind: 'fact',   form: 'data',   source: 'Statistics office',   title: 'Factory orders fall 1.4%',
   why: 'Weak demand favours a cut, though the bank rarely cites orders.',
   fits: [{chain: 'rc', rel: 'supports', to: 'r2'}]},

  {id: 'i05', on: '2025-12-04', at: '08:00', kind: 'fact',   form: 'filing', source: 'Cell maker filing',   title: 'Pilot yield at 31%',
   why: 'Far below the 90% a car line needs.',
   fits: [{chain: 'ss', rel: 'led_to', to: 'b2', by: 'agent'}]},
  {id: 'i06', on: '2025-12-04', at: '10:15', kind: 'signal', form: 'data',   source: 'Container rate index', title: 'Spot freight down 12%',
   why: 'Rates fall as the queue clears, as your chain would expect.',
   fits: [{chain: 'ps', rel: 'supports', to: 'n5', by: 'agent'}, {chain: 'rc', rel: 'supports', to: 'r2'}]},
  {id: 'i07', on: '2025-12-04', at: '12:20', kind: 'hype',   form: 'story',  source: 'Finance newsletter',  title: '‘A cut is a done deal’',
   why: 'Opinion with no new data; widely forwarded.', more: 8,
   fits: [{chain: 'rc', rel: 'related', to: 'r2'}]},
  {id: 'i08', on: '2025-12-04', at: '16:45', kind: 'fact',   form: 'filing', source: 'Carrier advisory',    title: 'Carriers drop strike surcharge',
   why: 'The surcharge your chain cites is withdrawn.',
   fits: [{chain: 'ps', rel: 'related', to: 'n7', by: 'agent'}]},

  {id: 'i09', on: '2025-12-05', at: '07:50', kind: 'fact',   form: 'story',  source: 'Trade press',         title: 'Grocer holds December prices',
   why: 'Cuts against Retailers pass costs on; kept so the chain stays honest.',
   fits: [{chain: 'ps', rel: 'contradicts', to: 'n8', by: 'agent'}]},
  {id: 'i10', on: '2025-12-05', at: '08:30', kind: 'fact',   form: 'data',   source: 'Labour department',   title: 'Payrolls add 38,000',
   why: 'The weakest month this year; jobs data moves this bank most.', more: 14,
   fits: [{chain: 'rc', rel: 'led_to', to: 'r2', by: 'agent'}]},
  {id: 'i11', on: '2025-12-05', at: '09:10', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'January cut odds 47% → 63%',
   why: 'The largest one-day move on this question.',
   fits: [{chain: 'rc', rel: 'supports', to: 'i10', by: 'agent'}]},
  {id: 'i12', on: '2025-12-05', at: '11:00', kind: 'signal', form: 'data',   source: 'Metals exchange',     title: 'Copper stocks at five-year low',
   why: 'On your topic Supply chains; no chain covers metals.', fits: []},
  {id: 'i13', on: '2025-12-05', at: '14:25', kind: 'hype',   form: 'story',  source: 'Business magazine',   title: '‘Ports are back to normal’',
   why: 'Throughput was 71% that day; the headline outruns it.',
   fits: [{chain: 'ps', rel: 'related', to: 'n4'}]},

  {id: 'i14', on: '2025-12-06', at: '10:30', kind: 'fact',   form: 'story',  source: 'Wire service',        title: 'Rail union opens strike ballot',
   why: 'The same pattern that began your port chain.', more: 5, fits: []},
  {id: 'i15', on: '2025-12-06', at: '17:00', kind: 'signal', form: 'data',   source: 'Job listings tracker', title: 'Cell engineer listings halve',
   why: 'Hiring slows before output does.',
   fits: [{chain: 'ss', rel: 'supports', to: 'i05'}]},

  {id: 'i16', on: '2025-12-07', at: '09:20', kind: 'hype',   form: 'story',  source: 'Tech blog',           title: '‘Breakthrough’ 900 km cell',
   why: 'A coin-sized lab cell; no pack data.', more: 4,
   fits: [{chain: 'ss', rel: 'contradicts', to: 'b2'}]},
  {id: 'i17', on: '2025-12-07', at: '18:40', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'Rail strike by March 18% → 34%',
   why: 'Moved on the ballot; sits with one other loose item.', fits: []},

  {id: 'i18', on: '2025-12-08', at: '08:15', kind: 'fact',   form: 'story',  source: 'Wire service',        title: 'Deputy governor: ‘no hurry’',
   why: 'A voting member arguing against your claim.', more: 7,
   fits: [{chain: 'rc', rel: 'contradicts', to: 'i10', by: 'agent'}]},
  {id: 'i19', on: '2025-12-08', at: '10:05', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'Price rise odds 62% → 81%',
   why: 'Traders expect the rise a day before the figure.',
   fits: [{chain: 'ps', rel: 'supports', to: 'n8'}]},
  {id: 'i20', on: '2025-12-08', at: '11:30', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'Cars by 2027 odds 22% → 15%',
   why: 'Moved after the yield filing.',
   fits: [{chain: 'ss', rel: 'supports', to: 'i05', by: 'agent'}]},
  {id: 'i21', on: '2025-12-08', at: '13:45', kind: 'hype',   form: 'post',   source: 'Investor thread',     title: '‘Sodium cells end lithium’',
   why: 'On your topic Batteries; outside the solid-state claim.', fits: []},
  {id: 'i22', on: '2025-12-08', at: '16:00', kind: 'fact',   form: 'data',   source: 'Port Authority',      title: 'Port throughput back to 94%',
   why: 'Marks the end of the disruption.',
   fits: [{chain: 'ps', rel: 'related', to: 'n4', by: 'agent'}]},

  {id: 'i23', on: '2025-12-09', at: '08:30', kind: 'fact',   form: 'data',   source: 'Statistics office',   title: 'Shelf prices up 0.9%',
   why: 'The December figure your claim is about.', more: 21,
   fits: [{chain: 'ps', rel: 'led_to', to: 'n8', by: 'agent'}, {chain: 'rc', rel: 'contradicts', to: 'i10'}]},
  {id: 'i24', on: '2025-12-09', at: '08:32', kind: 'fact',   form: 'data',   source: 'Statistics office',   title: 'Food up 1.6%, goods 0.4%',
   why: 'Imported food rose most, which fits a shipping cause.',
   fits: [{chain: 'ps', rel: 'supports', to: 'i23'}]},
  {id: 'i25', on: '2025-12-09', at: '09:05', kind: 'signal', form: 'market', source: 'Prediction market',   title: 'January cut odds 63% → 52%',
   why: 'Fell within an hour of the price figure.',
   fits: [{chain: 'rc', rel: 'contradicts', to: 'i10', by: 'agent'}]},
  {id: 'i26', on: '2025-12-09', at: '09:50', kind: 'hype',   form: 'post',   source: 'Viral thread',        title: '‘The strike broke Christmas’',
   why: 'Shared 40,000 times; overstates a 0.9% rise.', more: 12,
   fits: [{chain: 'ps', rel: 'related', to: 'i23'}]},
  {id: 'i27', on: '2025-12-09', at: '10:10', kind: 'hype',   form: 'post',   source: 'Markets commentator', title: '‘The January cut is dead’',
   why: 'A reaction to one figure; odds are still above half.',
   fits: [{chain: 'rc', rel: 'related', to: 'i10'}]},
  {id: 'i28', on: '2025-12-09', at: '11:40', kind: 'fact',   form: 'filing', source: 'Supplier filing',     title: 'Supplier cancels separator order',
   why: 'Kept on a private basis.', priv: 'Matches your note from the supplier call on 2 December.',
   fits: [{chain: 'ss', rel: 'supports', to: 'i05'}]},
  {id: 'i29', on: '2025-12-09', at: '12:15', kind: 'signal', form: 'data',   source: 'Government bond market', title: 'Two-year yield up 9 points',
   why: 'Bond traders are pricing fewer cuts.',
   fits: [{chain: 'rc', rel: 'contradicts', to: 'i10'}]},
  {id: 'i30', on: '2025-12-09', at: '14:20', kind: 'signal', form: 'data',   source: 'Energy price bulletin', title: 'Diesel slips 3%',
   why: 'On your topic Prices; fuel sits outside every chain.', fits: []}
];

/* Public chains other people attached to Port strike. target is the chain each is attached to; touches says which of its own
   nodes bears on which node there. */
const LAYERS = [
  { id: 'L1', title: 'Queue data', author: 'Idris Okafor', stance: 'supports', target: 'ps', hue: 205,
    claim: 'Ship queues tripled within a week of the walkout.',
    nodes: [
      {id: 'a1', kind: 'fact',   on: '2025-10-18', label: 'Four ships at anchor', source: 'Harbor radio log'},
      {id: 'a2', kind: 'fact',   on: '2025-10-25', label: 'Queue reaches 31',     source: 'Vessel tracking count'},
      {id: 'a3', kind: 'signal', on: '2025-11-01', label: 'Median wait 11 days',  source: 'Shipping line notices'}],
    touches: [{from: 'a2', node: 'n4'}, {from: 'a3', node: 'n5'}] },
  { id: 'L8', title: 'Satellite counts', author: 'Omar Haddad', stance: 'supports', target: 'L1', hue: 172,
    claim: 'Satellite imagery confirms the size of the queue.',
    nodes: [
      {id: 'h1', kind: 'fact', on: '2025-10-16', label: 'First pass, 5 hulls',   source: 'Open satellite archive'},
      {id: 'h2', kind: 'fact', on: '2025-10-22', label: 'Second pass, 29 hulls', source: 'Open satellite archive'}],
    touches: [{from: 'h2', node: 'a2'}] },
  { id: 'L2', title: 'Retail margins', author: 'Lena Vogt', stance: 'supports', target: 'ps', hue: 330,
    claim: 'Shops raised prices by the size of the surcharge, no more.',
    nodes: [
      {id: 'm1', kind: 'fact', on: '2025-11-08', label: 'Surcharges on invoices', source: 'Wholesale invoices'},
      {id: 'm2', kind: 'fact', on: '2025-11-15', label: 'Margins held flat',      source: 'Retailer quarterly filings'},
      {id: 'm3', kind: 'fact', on: '2025-12-06', label: 'Shelf tags repriced',    source: 'Store price survey'}],
    touches: [{from: 'm1', node: 'n7'}, {from: 'm2', node: 'n8'}, {from: 'm3', node: 'i23'}] },
  { id: 'L3', title: 'Holiday demand', author: 'Tomás Reyes', stance: 'disputes', target: 'ps', hue: 62,
    claim: 'Holiday demand, not the strike, set December prices.',
    nodes: [
      {id: 'd1', kind: 'signal', on: '2025-11-23', label: 'Card spending up 6%', source: 'Payments network report'},
      {id: 'd2', kind: 'fact',   on: '2025-11-30', label: 'Parcel volumes peak', source: 'Postal service figures'},
      {id: 'd3', kind: 'point',  on: '2025-12-09', label: 'Demand set prices',   source: 'Held up by two pieces of evidence'}],
    touches: [{from: 'd1', node: 'n8'}, {from: 'd3', node: 'i23'}] },
  { id: 'L7', title: 'Card spending', author: 'Hana Sato', stance: 'disputes', target: 'L3', hue: 112,
    claim: 'After inflation, card spending did not rise.',
    nodes: [
      {id: 'c1', kind: 'fact', on: '2025-11-26', label: 'Real spending flat', source: 'Statistics office release'},
      {id: 'c2', kind: 'fact', on: '2025-12-02', label: 'Baskets shrank',     source: 'Supermarket panel data'}],
    touches: [{from: 'c1', node: 'd1'}] },
  { id: 'L4', title: 'Early rates', author: 'Priya Nair', stance: 'disputes', target: 'ps', hue: 28,
    claim: 'Freight rates were climbing before the walkout.',
    nodes: [
      {id: 'e1', kind: 'signal', on: '2025-10-03', label: 'Spot rates up 18%',        source: 'Container rate index'},
      {id: 'e2', kind: 'fact',   on: '2025-10-10', label: 'Carriers add surcharge',   source: 'Carrier customer advisory'},
      {id: 'e3', kind: 'point',  on: '2025-11-07', label: 'Rates rose before strike', source: 'Held up by two pieces of evidence'}],
    touches: [{from: 'e3', node: 'n5'}] },
  { id: 'L6', title: 'Tariff timing', author: 'Aiko Tanaka', stance: 'disputes', target: 'ps', hue: 355,
    claim: 'New tariffs, not the strike, raised import costs in November.',
    nodes: [
      {id: 't1', kind: 'fact',  on: '2025-10-31', label: 'Tariff takes effect',  source: 'Customs gazette'},
      {id: 't2', kind: 'fact',  on: '2025-11-14', label: 'Customs bills rise',   source: 'Broker fee schedules'},
      {id: 't3', kind: 'point', on: '2025-11-20', label: 'Tariffs lifted costs', source: 'Held up by two pieces of evidence'}],
    touches: [{from: 't2', node: 'n7'}, {from: 't3', node: 'n8'}] },
  { id: 'L5', title: 'Wage rise', author: 'Jonas Berg', stance: 'neither', target: 'ps', hue: 260, grey: true,
    claim: 'A minimum wage rise was announced in the second week of December.',
    nodes: [
      {id: 'w1', kind: 'fact', on: '2025-11-27', label: 'Pay review published', source: 'Pay commission report'},
      {id: 'w2', kind: 'fact', on: '2025-12-09', label: 'Wage rise announced',  source: 'Labour ministry notice'}],
    touches: [{from: 'w2', node: 'i23'}] }
];
LAYERS.forEach(l => { l.links = l.nodes.slice(1).map((n, i) => ({from: l.nodes[i].id, to: n.id, rel: 'led_to'})); l.nodes.forEach(n => n.spine = true); });

/* What she steers with. Topics are held by the site; priors and notes are held by her agent alone. */
const TOPICS = [
  {name: 'Ports', chains: ['ps']}, {name: 'Freight', chains: ['ps']}, {name: 'Prices', chains: ['ps', 'rc']},
  {name: 'Interest rates', chains: ['rc']}, {name: 'Jobs data', chains: ['rc']}, {name: 'Batteries', chains: ['ss']},
  {name: 'Supply chains', chains: []}
];
const PRIORS = [
  'This bank follows jobs data, not speeches.',
  'Treat a battery range claim with no pack data as Hype.',
  'The strike explains most of the price rise, not all of it.'
];
const NOTES = [
  {title: 'Supplier call', sub: 'Notes · 2 December'},
  {title: 'Broker rate sheet', sub: 'Spreadsheet · November'},
  {title: 'Retail pricing memo', sub: 'Document · 14 pages'}
];
