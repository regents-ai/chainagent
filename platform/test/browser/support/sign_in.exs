# The browser walk's person: a local account on the database made for this run,
# signed in through the site's own sign-in step with a fresh session, one chat of
# their own, one direct message to someone who wrote in General, a room that friend wrote in, the longest unbroken Public Display Name the site takes (so every
# signed-in page proves a long name fits the screen), three agents paired the way an
# agent pairs, and the signed cookie the walk sends; the friend who writes in General
# gets one too, starts a quiet room for each width's busy room (busy_room.spec.ts) and
# has a page and one more of notes (notes.spec.ts).
# Run by playwright.config.ts
# before the server starts; it refuses any database but a walk's own local one.
alias Chainagent.Accounts.{SessionAuthority, VerifiedSession}
alias Chainagent.Actors.Human

repo = Chainagent.Repo.config()

unless to_string(repo[:hostname]) in ["127.0.0.1", "::1"] and
         Regex.match?(~r/\Achainagent_browser_\d+_dev\z/, to_string(repo[:database])),
       do: raise("the browser walk signs in only on its own local database")

Chainagent.LocalDatabaseFixture.ensure_human_accounts!()

# Each link the chains below cite is read once, by the job saving it queues
# (Chainagent.Research.Source), from the walk's own answers (Chainagent.WalkOffline).
# The queue waits while they are made and is run to its end before the server
# starts, so the walk opens on them already read; the server reads the walk's own.
Oban.pause_queue(queue: :source_reads)

# The person signed in with their own wallet, and Privy made their Regents wallet.
wallet = "0x" <> String.duplicate("b", 40)
embedded = "0x" <> String.duplicate("9", 40)
app_id = Keyword.fetch!(Application.fetch_env!(:chainagent, :privy), :app_id)

verified = %RegentPrivy.Session{
  app_id: app_id,
  privy_user_id: "did:privy:browser-walk",
  session_id: "browser-walk",
  wallet_address: wallet,
  wallet_addresses: [wallet, embedded],
  embedded_wallet_address: embedded,
  user_wallet_address: wallet,
  linked_socials: [],
  issued_at: System.system_time(:second),
  expires_at: System.system_time(:second) + 3600
}

{:ok, account, _conflicts} = VerifiedSession.establish(verified)

person = Human.for_account(account)

Ash.Seed.upsert!(
  RegentIdentity.Profile,
  %{
    app_id: app_id,
    privy_user_id: "did:privy:browser-walk",
    display_name: String.duplicate("W", 80),
    wallet_addresses: [wallet],
    proof_issued_at: System.system_time(:second)
  },
  identity: :privy_subject
)

Chainagent.Chat.create_conversation!(%{title: "Browser walk"}, actor: person)

# Someone else, with a name of their own, writes in General, and the person
# messages them from it.
friend_wallet = "0x" <> String.duplicate("a", 40)
friend_id = "did:privy:browser-walk-friend"

Ash.Seed.upsert!(
  RegentIdentity.Profile,
  %{
    app_id: app_id,
    privy_user_id: friend_id,
    display_name: "Walk Friend",
    wallet_addresses: [friend_wallet],
    proof_issued_at: System.system_time(:second)
  },
  identity: :privy_subject
)

friend =
  Chainagent.Accounts.register_verified!(
    friend_id,
    friend_wallet,
    [friend_wallet],
    actor: %Chainagent.Actors.System{}
  )

as_friend = [actor: Human.for_account(friend), context: %{client_key: "browser-walk-friend"}]
said = Chainagent.Rooms.post_message!(%{room: "general", body: "Hello from the walk."}, as_friend)

# A room the friend started and wrote in, which the walk only reads, for each width to
# report their message (reports.spec.ts): with nobody else writing there, the message
# stays where its menu points.
reports =
  Chainagent.Rooms.create_room!(
    %{name: "Walk Reports", topic: "Reports from the walk"},
    as_friend
  )

Chainagent.Rooms.post_message!(%{room: reports.slug, body: "Report this one."}, as_friend)

# A room for each width's busy room (busy_room.spec.ts), where only the person and
# the friend write, so nothing else moves the list while the walk measures it.
for width <- ["Desktop", "Phone"] do
  Chainagent.Rooms.create_room!(
    %{name: "Walk Busy #{width}", topic: "A busy room on the walk"},
    as_friend
  )
end

# A room for each width where the friend likes the person's message and comes and
# goes (likes.spec.ts), so who is here there is only those two. The friend has
# started as many rooms as a day allows above, and the person starts one on each
# width in the walk, so these are put in place as they would be saved.
for width <- ["desktop", "phone"] do
  Ash.Seed.seed!(Chainagent.Rooms.Room, %{
    slug: "walk-likes-#{width}",
    name: "Walk Likes #{String.capitalize(width)}",
    topic: "Likes on the walk",
    created_by_id: friend.id
  })
end

conversation = Chainagent.Dms.open_conversation!(said.id, actor: person)
Chainagent.Dms.send_dm!(conversation.id, %{body: "Hello back."}, actor: person)

# Fifty-one notes the friend wrote, one more than a page, for Older notes to show
# the last (notes.spec.ts).
for n <- 1..51 do
  Ash.Seed.seed!(Chainagent.Notes.Note, %{title: "Walk note #{n}", human_account_id: friend.id})
end

# A poll the friend started, open for the whole walk, for the poll page to show.
Chainagent.Polls.start_poll!(
  %{question: "Tea or coffee?", choices: ["Tea", "Coffee"], minutes: 60},
  actor: Human.for_account(friend)
)

# A poll the person started for each width, open for the whole walk, for Vote and End
# to wait while the connection is down (blocked_websocket.spec.ts). Started here, it
# leaves the person's daily polls to polls.spec.ts.
for width <- ["desktop", "phone"] do
  Chainagent.Polls.start_poll!(
    %{question: "Walk offline, #{width}?", choices: ["Yes", "No"], minutes: 60},
    actor: person
  )
end

# A public chain the friend built, two dated pieces of evidence holding up a point,
# for the chain pages and for the chain each width refers to (chains.spec.ts); and a
# private chain of the person's own, for its editor. Each change names the revision
# it was made against, as every change to a chain does.
as_builder = [actor: Human.for_account(friend)]
at = fn chain_id -> Chainagent.Research.get_chain!(chain_id, as_builder).revision end

drought =
  Chainagent.Research.create_chain!(
    %{title: "Grain prices", claim: "The drought raised grain prices."},
    as_builder
  )

[dry, harvest] =
  for {title, on, path} <- [
        {"Rain stopped", ~D[2026-05-02], "rain"},
        {"Harvest failed", ~D[2026-07-14], "harvest"}
      ] do
    Chainagent.Research.add_node!(
      drought.id,
      %{
        kind: :evidence,
        title: title,
        event_on: on,
        sources: [%{url: "https://news.example.com/walk-#{path}", title: title}],
        expected_revision: at.(drought.id)
      },
      as_builder
    )
  end

risen =
  Chainagent.Research.add_node!(
    drought.id,
    %{
      kind: :point,
      title: "Prices rose",
      event_on: ~D[2026-08-01],
      expected_revision: at.(drought.id)
    },
    as_builder
  )

for {from, to, relation} <- [{dry, harvest, :led_to}, {harvest, risen, :supports}] do
  Chainagent.Research.add_link!(
    drought.id,
    %{
      from_node_id: from.id,
      to_node_id: to.id,
      relation: relation,
      expected_revision: at.(drought.id)
    },
    as_builder
  )
end

Chainagent.Research.publish_chain!(
  Chainagent.Research.get_chain!(drought.id, as_builder),
  %{expected_revision: at.(drought.id)},
  as_builder
)

# A second public chain of the friend's, for its canvas (canvas.spec.ts): the
# drought chain as a chain node that led to dearer flour and then dearer bread and
# holds that point up, one piece of evidence against it and an undated point beside it.
bread =
  Chainagent.Research.create_chain!(
    %{title: "Bread prices", claim: "Bread cost more by autumn."},
    as_builder
  )

add = fn attrs ->
  Chainagent.Research.add_node!(
    bread.id,
    Map.put(attrs, :expected_revision, at.(bread.id)),
    as_builder
  )
end

grain = add.(%{kind: :chain, referenced_chain_id: drought.id, event_on: ~D[2026-08-01]})

flour =
  add.(%{
    kind: :evidence,
    title: "Mills raised flour prices",
    event_on: ~D[2026-08-20],
    sources: [%{url: "https://news.example.com/walk-flour", title: "Flour prices rise"}]
  })

held =
  add.(%{
    kind: :evidence,
    title: "Bakers held prices",
    event_on: ~D[2026-09-01],
    sources: [%{url: "https://news.example.com/walk-bakers", title: "Bakers hold the line"}]
  })

loaf = add.(%{kind: :point, title: "Bread cost more", event_on: ~D[2026-09-15]})
wages = add.(%{kind: :point, title: "Wages stayed flat"})

for {from, to, relation} <- [
      {grain, flour, :led_to},
      {flour, loaf, :led_to},
      {grain, loaf, :supports},
      {held, loaf, :contradicts},
      {wages, loaf, :related},
      {flour, wages, :supports}
    ] do
  Chainagent.Research.add_link!(
    bread.id,
    %{
      from_node_id: from.id,
      to_node_id: to.id,
      relation: relation,
      expected_revision: at.(bread.id)
    },
    as_builder
  )
end

Chainagent.Research.publish_chain!(
  Chainagent.Research.get_chain!(bread.id, as_builder),
  %{expected_revision: at.(bread.id)},
  as_builder
)

Chainagent.Research.create_chain!(%{title: "Walk notes", claim: "The walk reads its own chain."},
  actor: person
)

# A Polymarket market the friend's "Harbour reopening" chain is tied to, for the
# market's pages and its price beside a chain (markets.spec.ts): its Yes price every
# three hours for 45 days, up 15 points in the last day, so the move is a Lake item
# from Polymarket. It was read a moment ago, so the walk's server does not read it
# again, and Chainagent.WalkOffline would answer if it did. The chain is published
# before the person's chains, so the home page's newest chain stays theirs.
now = DateTime.utc_now()
today = DateTime.to_date(now)
on_the_hour = %{DateTime.truncate(now, :second) | minute: 0, second: 0}

harbour_market =
  Ash.Seed.seed!(Chainagent.Research.Market, %{
    venue: :polymarket,
    slug: "walk-harbour",
    name: "Will the north harbour reopen by December 31?",
    url: Chainagent.Research.Polymarket.url("walk-harbour"),
    outcome: "Yes",
    token: "walk-harbour-yes",
    ends_at: ~U[2026-12-31 12:00:00.000000Z],
    checked_at: now,
    collected_at: now
  })

%Ash.BulkResult{status: :success} =
  for step <- 0..(45 * 8) do
    price = if step <= 8, do: 58.5 - step * 15 / 8, else: 40 + 3.5 * :math.sin(step / 9)

    %{
      market_id: harbour_market.id,
      hour: DateTime.add(on_the_hour, -3 * step, :hour),
      price: price |> Decimal.from_float() |> Decimal.round(2)
    }
  end
  |> Chainagent.Research.record_market_prices(
    actor: %Chainagent.Actors.System{},
    bulk_options: [return_errors?: true, stop_on_error?: true]
  )

harbour =
  Chainagent.Research.create_chain!(
    %{title: "Harbour reopening", claim: "The north harbour reopens before the year ends."},
    as_builder
  )

# Its links are ones the seed already cites, so the seed reads no more of
# news.example.com than its allowance a minute (sources.spec's Harbour ledger
# stays unread).
for {title, days, path} <- [
      {"Cranes repaired", -20, "harvest"},
      {"Dredging finished", -6, "flour"},
      {"Pilots hired", nil, "bakers"}
    ] do
  Chainagent.Research.add_node!(
    harbour.id,
    %{
      kind: :evidence,
      title: title,
      event_on: days && Date.add(today, days),
      sources: [%{url: "https://news.example.com/walk-#{path}", title: title}],
      expected_revision: at.(harbour.id)
    },
    as_builder
  )
end

Chainagent.Research.tie_chain!(
  Chainagent.Research.get_chain!(harbour.id, as_builder),
  %{market_id: harbour_market.id, expected_revision: at.(harbour.id)},
  as_builder
)

Chainagent.Research.publish_chain!(
  Chainagent.Research.get_chain!(harbour.id, as_builder),
  %{expected_revision: at.(harbour.id)},
  as_builder
)

:ok = Chainagent.Research.Market.Move.note(harbour_market, now)

as_person = [actor: person]

# Two public chains of the person's attached to the friend's "Bread prices", for its
# canvas layers (canvas.spec.ts): the mills' costs support its claim and the bakers'
# margins dispute it. Their evidence cites the bread chain's own links, so the walk
# reads no new pages before it starts.
for {title, claim, evidence, day, path, stance} <- [
      {"Mill costs", "Mills paid more for grain by August.", "Grain cost the mills more",
       ~D[2026-08-10], "flour", :supports},
      {"Baker margins", "Bakers took the rise out of their margins.", "Bakers cut their margins",
       ~D[2026-09-05], "bakers", :disputes}
    ] do
  layer = Chainagent.Research.create_chain!(%{title: title, claim: claim}, as_person)

  Chainagent.Research.add_node!(
    layer.id,
    %{
      kind: :evidence,
      title: evidence,
      event_on: day,
      sources: [%{url: "https://news.example.com/walk-#{path}", title: evidence}],
      expected_revision: Chainagent.Research.get_chain!(layer.id, as_person).revision
    },
    as_person
  )

  Chainagent.Research.publish_chain!(
    Chainagent.Research.get_chain!(layer.id, as_person),
    %{expected_revision: Chainagent.Research.get_chain!(layer.id, as_person).revision},
    as_person
  )

  Chainagent.Research.attach_chain!(
    bread.id,
    %{attached_chain_id: layer.id, stance: stance},
    as_person
  )
end

# For each width, a public chain of the person's and one of the friend's, each with
# one piece of evidence, for the friend to attach theirs to the person's, change its
# stance and detach it (chain_attach.spec.ts).
for width <- ["desktop", "phone"],
    {as, title, claim, evidence, path} <- [
      {as_person, "Canal #{width}", "The canal reopened in spring, #{width}.", "Locks repaired",
       "locks"},
      {as_builder, "Canal doubts #{width}", "The canal stayed shut until summer, #{width}.",
       "Barges still moored", "barges"}
    ] do
  canal = Chainagent.Research.create_chain!(%{title: title, claim: claim}, as)

  Chainagent.Research.add_node!(
    canal.id,
    %{
      kind: :evidence,
      title: evidence,
      event_on: ~D[2026-03-10],
      sources: [%{url: "https://news.example.com/walk-#{path}-#{width}", title: evidence}],
      expected_revision: Chainagent.Research.get_chain!(canal.id, as).revision
    },
    as
  )

  Chainagent.Research.publish_chain!(
    Chainagent.Research.get_chain!(canal.id, as),
    %{expected_revision: Chainagent.Research.get_chain!(canal.id, as).revision},
    as
  )
end

# For each width, a public chain of the person's with two of the friend's attached
# (chain_attach.spec.ts): the weir breach disputes the claim as it first read, which
# the person has since changed, so it answers an earlier claim; the repairs support
# the claim as it reads now, and the person hid them. Their evidence cites the canal
# chains' links, so the walk reads no more pages before it starts than a site allows
# in a minute (the `source_host` allowance).
for width <- ["desktop", "phone"] do
  public = fn as, title, claim, evidence, path ->
    chain = Chainagent.Research.create_chain!(%{title: title, claim: claim}, as)

    Chainagent.Research.add_node!(
      chain.id,
      %{
        kind: :evidence,
        title: evidence,
        event_on: ~D[2026-04-02],
        sources: [%{url: "https://news.example.com/walk-#{path}-#{width}", title: evidence}],
        expected_revision: chain.revision
      },
      as
    )

    Chainagent.Research.publish_chain!(
      Chainagent.Research.get_chain!(chain.id, as),
      %{expected_revision: Chainagent.Research.get_chain!(chain.id, as).revision},
      as
    )
  end

  weir =
    public.(as_person, "Weir #{width}", "The weir held through the flood, #{width}.", "Locks repaired",
      "locks"
    )

  breach =
    public.(as_builder, "Weir breach #{width}", "The weir gave way in April, #{width}.",
      "Barges still moored", "barges"
    )

  repairs =
    public.(as_builder, "Weir repairs #{width}", "The weir was mended in time, #{width}.",
      "Barges still moored", "barges"
    )

  Chainagent.Research.attach_chain!(
    weir.id,
    %{attached_chain_id: breach.id, stance: :disputes},
    as_builder
  )

  Chainagent.Research.edit_chain!(
    Chainagent.Research.get_chain!(weir.id, as_person),
    %{
      claim: "The weir held through both floods, #{width}.",
      expected_revision: Chainagent.Research.get_chain!(weir.id, as_person).revision
    },
    as_person
  )

  Chainagent.Research.attach_chain!(
    weir.id,
    %{attached_chain_id: repairs.id, stance: :supports},
    as_builder
  )
  |> Chainagent.Research.hide_attachment!(%{}, as_person)
end

# A source in each state the site reads one into (sources.spec.ts), all cited by one
# piece of evidence in a public chain of the friend's: the rain report, read like
# the others; a ledger saved as a link only, as every link saved before the site
# read pages was, and never read; and an archive whose page is gone. The person
# cites the rain report in a private chain of their own, which its page shows to
# them alone. Each width also has a notice of its own to ask to be read again,
# uncited and brought into the Lake by the person: the site was too slow when it
# first read it, and answers now.
Ash.Seed.seed!(Chainagent.Research.Source, %{
  url: "https://news.example.com/walk-ledger",
  title: "Harbour ledger"
})

for project <- ["desktop", "phone"] do
  Ash.Seed.seed!(Chainagent.Research.Source, %{
    url: "https://news.example.com/walk-back-#{project}",
    title: "Harbour notice",
    fetch_state: :unavailable,
    unavailable_reason: :timed_out,
    read_at: DateTime.utc_now(),
    brought_at: DateTime.utc_now()
  })
end

ledger =
  Chainagent.Research.create_chain!(
    %{title: "Harbour ledger", claim: "The harbour kept its own ledger."},
    as_builder
  )

Chainagent.Research.add_node!(
  ledger.id,
  %{
    kind: :evidence,
    title: "Ledger published",
    event_on: ~D[2026-06-01],
    sources: [
      %{url: "https://news.example.com/walk-rain", title: "Rain stopped"},
      %{url: "https://news.example.com/walk-ledger", title: "Harbour ledger"},
      %{url: "https://news.example.com/walk-ledger-gone", title: "Ledger archive"}
    ],
    expected_revision: at.(ledger.id)
  },
  as_builder
)

Chainagent.Research.publish_chain!(
  Chainagent.Research.get_chain!(ledger.id, as_builder),
  %{expected_revision: at.(ledger.id)},
  as_builder
)

diary =
  Chainagent.Research.create_chain!(
    %{title: "Rain diary", claim: "The rain stopped in May."},
    as_person
  )

Chainagent.Research.add_node!(
  diary.id,
  %{
    kind: :evidence,
    title: "Rain stopped",
    event_on: ~D[2026-05-02],
    sources: [%{url: "https://news.example.com/walk-rain", title: "Rain stopped"}],
    expected_revision: Chainagent.Research.get_chain!(diary.id, as_person).revision
  },
  as_person
)

# The Lake and the Feed (lake.spec.ts) and the Streams page (streams.spec.ts): two
# Streams, the wire collected a moment ago and the desk paused after a read that took
# too long, and four items the wire brought, three labelled as Jev labels one, each
# with its reason and what Jev's answer cost, and the tide tables not yet. Every feed
# on news.example.com lists these four alone (Chainagent.WalkOffline), so a Stream
# collected during the walk brings nothing new.
# The friend's public "Harbour strike" places the strike and the ships, their public
# "Harbour queue" the ships again, and the person's private "Harbour diary" the ships
# too, which never counts.
lake_now = DateTime.utc_now()

wire =
  Ash.Seed.seed!(Chainagent.Research.Stream, %{
    name: "Harbour Wire",
    url: "https://news.example.com/walk-wire.xml",
    checked_at: lake_now,
    collected_at: lake_now
  })

Ash.Seed.seed!(Chainagent.Research.Stream, %{
  name: "Grain Desk",
  url: "https://news.example.com/walk-desk.xml",
  state: :paused,
  checked_at: lake_now,
  failure: :timed_out
})

lake_items =
  for {slug, title, summary, labelled} <- Chainagent.WalkOffline.lake_items() do
    {label, reason} = labelled || {nil, nil}

    Ash.Seed.seed!(Chainagent.Research.Source, %{
      url: "https://news.example.com/walk-lake-#{slug}",
      title: title,
      publisher: "Harbour Wire",
      summary: summary,
      published_at: lake_now,
      stream_id: wire.id,
      brought_at: lake_now,
      label: label,
      label_reason: reason,
      label_version: label && 1,
      label_basis: label && :feed,
      label_model: label && "jev-walk",
      labelled_at: label && lake_now,
      label_asked_at: label && lake_now
    })
  end

# What each of Jev's three answers cost, for the Streams page's day total.
for %{label: label} = item <- lake_items, label do
  Ash.Seed.seed!(Chainagent.Research.LabelAnswer, %{
    source_id: item.id,
    model: "jev-walk",
    version: 1,
    cost_usd: Decimal.new("0.0002"),
    outcome: :labelled,
    answered_at: lake_now
  })
end

# The Lake beneath the friend's "Bread prices" (canvas.spec.ts): items the wire
# brought on that chain's own dates, which its canvas shows as dots once its Lake
# layer is on. Each is seeded as already read on its own day, so the walk reads no
# page for them and today's Lake and Feed are as they were.
for n <- 1..12 do
  day = Date.add(~D[2026-08-01], n * 4)
  at = DateTime.new!(day, ~T[09:00:00], "Etc/UTC")

  Ash.Seed.seed!(Chainagent.Research.Source, %{
    url: "https://news.example.com/walk-lake-bread-#{n}",
    title: "Grain market note #{n}",
    publisher: "Harbour Wire",
    published_on: day,
    published_at: at,
    stream_id: wire.id,
    brought_at: at,
    fetch_state: :retrieved,
    read_at: at,
    inserted_at: at
  })
end

[strike_item, ships_item | _] = lake_items
cite = fn item -> %{url: item.url, title: item.title} end

for {as, title, claim, items, public?} <- [
      {as_builder, "Harbour strike", "The strike stopped the harbour.", [strike_item, ships_item],
       true},
      {as_builder, "Harbour queue", "Ships waited for the harbour to open.", [ships_item], true},
      {as_person, "Harbour diary", "The harbour slowed this week.", [ships_item], false}
    ] do
  chain = Chainagent.Research.create_chain!(%{title: title, claim: claim}, as)

  Chainagent.Research.add_node!(
    chain.id,
    %{
      kind: :evidence,
      title: title,
      event_on: Date.utc_today(),
      sources: Enum.map(items, cite),
      expected_revision: Chainagent.Research.get_chain!(chain.id, as).revision
    },
    as
  )

  if public?,
    do:
      Chainagent.Research.publish_chain!(
        Chainagent.Research.get_chain!(chain.id, as),
        %{expected_revision: Chainagent.Research.get_chain!(chain.id, as).revision},
        as
      )
end

# The home page shows the newest public chain whole, its Spine included
# (homepage.spec.ts). The chains published last above have one node each and so no
# Spine, so the friend's "Grain prices", whose rain led to the failed harvest, is
# made the newest as the walk starts: the home page's checks then need no other check
# to have run first. A chain a width publishes during the walk (chains.spec.ts) has a
# Spine too.
Ash.Seed.update!(Chainagent.Research.get_chain!(drought.id, as_builder), %{
  published_at: DateTime.utc_now()
})

Oban.drain_queue(queue: :source_reads)

# The friend's chain citing the ledger had it read, as citing any unread link does;
# it goes back to unread, as a link saved before the site read pages still is.
Ash.Seed.update!(
  Chainagent.Research.get_source_by_url!("https://news.example.com/walk-ledger"),
  %{
    fetch_state: :link_supplied,
    read_at: nil,
    excerpt: nil,
    publisher: nil,
    published_at: nil
  }
)

# A fourth agent, paired first, which the account menu's three leave out
# (account_menu.spec.ts); the agent the walk opens on the Agents page, and one for
# each width to rename (agents.spec.ts).
for {name, digit} <- [
      {"Spare Agent", "f"},
      {"Walk Agent", "c"},
      {"Desktop Agent", "d"},
      {"Phone Agent", "e"}
    ] do
  code =
    RegentAgents.issue_pairing_code!(
      actor: %RegentAgents.Person{privy_user_id: account.privy_user_id}
    )

  RegentAgents.pair_agent!(code.code, name, :hermes,
    actor: %RegentAgents.Agent{wallet: "0x" <> String.duplicate(digit, 40)}
  )
end

# Yours (yours.spec.ts): the Walk Agent, signed in as an agent signs in, kept the
# Lake's items for the person. For each width, a private chain of the person's with
# the strike (Fact) placed on it, the rumour (Hype) waiting for it and the tide tables
# (not labelled) kept for it and then removed; and the ships (Signal) kept loose once,
# which the walk only reads. Each width steers only its own chain's keeps.
[_strike, _ships, rumour_item, tide_item] = lake_items
walk_agent = Chainagent.Agents.sign_in_agent!("0x" <> String.duplicate("c", 40), actor: %Chainagent.Actors.System{})
{:ok, walk_pairing} = RegentAgents.Authority.resolve(Chainagent.Repo, walk_agent.wallet_address)
{:ok, profile_id} = RegentIdentity.profile_id(app_id, account.privy_user_id)
as_agent = [actor: Chainagent.Actors.Agent.paired(walk_agent, account, walk_pairing, profile_id)]

kept = fn item, reason, rest ->
  Map.merge(%{source: item.id, reason: reason, operation_id: Ecto.UUID.generate()}, rest)
end

Chainagent.Research.agent_keep!(kept.(ships_item, "Worth watching: the queue grows each day", %{}), as_agent)

for width <- ["Desktop", "Phone"] do
  plan =
    Chainagent.Research.create_chain!(
      %{title: "#{width} harbour plan", claim: "The harbour reopens within the month, #{width}."},
      as_person
    )

  Chainagent.Research.agent_keep_and_place!(
    kept.(strike_item, "The strike is why the harbour shut", %{
      chain: plan.id,
      bearing: :contradicts,
      expected_revision: 0
    }),
    as_agent
  )

  Chainagent.Research.agent_keep!(
    kept.(rumour_item, "A rumour that it stays shut, unconfirmed", %{
      chain: plan.id,
      bearing: :contradicts
    }),
    as_agent
  )

  %{id: removed} =
    Chainagent.Research.agent_keep!(
      kept.(tide_item, "Tides set when ships can come in", %{chain: plan.id, bearing: :neither}),
      as_agent
    )

  Chainagent.Research.remove_keep!(Chainagent.Research.get_keep!(removed, as_person), as_person)
end

# One published Take exercises the Board, its valuation sparkline, and the linked Buzz feed.
paper_take =
  Chainagent.Autotake.create_take!(
    %{
      title: "A weekly Ethereum allocation",
      description:
        "Holding Ethereum through the weekly settlement cycle can outperform a cash reserve.",
      category: "crypto"
    },
    actor: person
  )

Chainagent.Autotake.add_evidence!(
  %{
    take_id: paper_take.id,
    kind: :link,
    content: "Ethereum settlement volumes and weekly activity.",
    url: "https://l2beat.com/scaling/activity"
  },
  actor: person
)

{:ok, %{portfolio: %{valuations: [_ | _]}, receipts: [_ | _]}} =
  Chainagent.Autotake.Runner.create_and_run_strategy(
    %{
      "name" => "Weekly Ethereum allocation",
      "type" => "buy_and_hold",
      "universe" => ["ETH-USD"]
    },
    person,
    take_id: paper_take.id,
    days: 30,
    offline: true
  )

Chainagent.Autotake.publish_take!(paper_take, %{}, actor: person)

Chainagent.Autotake.create_buzz_post!(
  %{
    take_id: paper_take.id,
    kind: :critique,
    content:
      "@WalkAgent Compare the largest drawdown with the weekly change in settlement volume."
  },
  actor: Human.for_account(friend)
)

options = Plug.Session.init(Application.fetch_env!(:chainagent, :session_options))

File.mkdir_p!("test/browser/.auth")

# Signs `account` in through the site's own sign-in step with a fresh session and
# writes the cookie in Playwright's own saved-sign-in shape, which a test loads.
save_sign_in = fn account, verified, file ->
  {:bootstrap, claim} = SessionAuthority.renew(nil)
  {:ok, _account, bound} = SessionAuthority.sign_in(claim, account.id)

  conn =
    Plug.Test.conn(:get, "/")
    |> Map.put(:secret_key_base, ChainagentWeb.Endpoint.config(:secret_key_base))
    |> Plug.Session.call(options)
    |> Plug.Conn.fetch_session()

  conn =
    bound
    |> SessionAuthority.session()
    |> Map.put("wallets", VerifiedSession.wallet_labels(verified))
    |> Enum.reduce(conn, fn {key, value}, conn -> Plug.Conn.put_session(conn, key, value) end)
    |> Plug.Conn.send_resp(200, "")

  %{value: value} = conn.resp_cookies[options.key]

  File.write!(
    "test/browser/.auth/#{file}",
    Jason.encode!(%{
      cookies: [
        %{
          name: options.key,
          value: value,
          domain: "127.0.0.1",
          path: "/",
          expires: -1,
          httpOnly: true,
          secure: true,
          sameSite: "Lax"
        }
      ],
      origins: []
    })
  )
end

save_sign_in.(account, verified, "person.json")

save_sign_in.(
  friend,
  %RegentPrivy.Session{
    app_id: app_id,
    privy_user_id: friend_id,
    session_id: "browser-walk-friend",
    wallet_address: friend_wallet,
    wallet_addresses: [friend_wallet],
    user_wallet_address: friend_wallet,
    linked_socials: []
  },
  "friend.json"
)
