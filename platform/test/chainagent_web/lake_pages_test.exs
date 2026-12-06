defmodule ChainagentWeb.LakePagesTest do
  # The Lake (`ChainagentWeb.LakeLive`), the Feed (`ChainagentWeb.FeedLive`) and the
  # Streams page (`ChainagentWeb.AdminStreamsLive`):
  # - the Lake shows a slice's items, newest first, with its counts, narrowed by label
  #   and by Stream, a page at a time, and steps to the slice before and back;
  # - the Feed shows the items public chains placed, ranked by the people who placed
  #   each, with how many people and public chains did and which chains, under the
  #   rule it ranks by, and never a private chain, as a list or as the Edition,
  #   in columns by label, the slice on screen kept across the switch;
  # - an item shows Waiting until Jev is asked; one Jev labels while either page is
  #   open shows its label and its reason there, and the Lake's counts with it,
  #   without a reload;
  # - a signed-in person brings a link into the Lake, which publishes it, a link
  #   only their private chain cited among them; a visitor is not offered Bring;
  # - an admin reads what Jev's answers cost today, two items' worth;
  # - an admin adds a Stream, sees what is wrong with an address before it is added,
  #   pauses, resumes and removes one, and reads why its last collect failed.
  # Jev is `Jev` below, a local server. test/browser/lake.spec.ts and streams.spec.ts
  # walk the pages themselves.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Accounts, Repo, Research}
  alias Chainagent.Research.{LabelAnswer, Source, Stream}

  @endpoint ChainagentWeb.Endpoint
  @reasons %{hype: "promotion", fact: "event", signal: "early_sign"}

  defmodule Jev do
    # Answers every question "fact_event".
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      answer = %{
        "model" => "jev-test",
        "answers" => %{
          "label" => %{"choice" => "fact_event"},
          "hype" => %{"choice" => "0"},
          "fact" => %{"choice" => "3"},
          "signal" => %{"choice" => "1"}
        },
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    jev = start_supervised!({Bandit, plug: Jev, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)
    restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    restore(:regent_jev, :api_key, "test-key")
    :ok
  end

  test "the Lake shows a slice by label and Stream, a page at a time, and takes a new label in place" do
    harbour = Ash.Seed.seed!(Stream, %{name: "Harbour", url: "https://harbour.example.com/feed"})
    grain = Ash.Seed.seed!(Stream, %{name: "Grain", url: "https://grain.example.com/feed"})

    strike = item!(harbour, "strike", :signal)
    ships = item!(harbour, "ships", nil)
    wheat = item!(grain, "wheat", :hype)

    {:ok, view, _html} = live(visitor(), "/lake")
    assert counts(view) == %{arrived: "3", hype: "1", fact: "0", signal: "1"}
    assert shown(view) == [wheat.id, ships.id, strike.id]
    assert has_element?(view, ~s(#lake-#{strike.id}-label[data-label="signal"][data-reason="early_sign"]))
    assert has_element?(view, ~s(#lake-#{ships.id}-label[data-label-state="waiting"]))
    assert view |> element("#lake-#{strike.id} .lake-item__summary") |> render() =~ "What the feed says of strike."

    # By Stream, then by label too; the counts are the Stream's, whatever the label.
    filter(view, %{"stream" => harbour.id})
    assert shown(view) == [ships.id, strike.id]
    assert counts(view) == %{arrived: "2", hype: "0", fact: "0", signal: "1"}
    filter(view, %{"stream" => harbour.id, "label" => "signal"})
    assert shown(view) == [strike.id]

    # A Stream the page never listed shows them all.
    filter(view, %{"stream" => Ecto.UUID.generate(), "label" => "all"})
    assert shown(view) == [wheat.id, ships.id, strike.id]

    # Jev labels the ships, the one item without a label, while the page is open: it
    # shows with its reason, and so do the counts.
    AshOban.Test.schedule_and_run_triggers({Source, :label})
    render(view)
    assert has_element?(view, ~s(#lake-#{ships.id}-label[data-label="fact"][data-reason="event"]))
    assert counts(view).fact == "1"

    # The hour before holds none of them; the newest slice has no later one.
    assert has_element?(view, "#lake-slice-later[disabled]")
    view |> element("#lake-slice-earlier") |> render_click()
    assert has_element?(view, "#lake-empty")
    view |> element("#lake-slice-later") |> render_click()
    assert shown(view) == [wheat.id, ships.id, strike.id]

    # A day holds the hour; past a page, More adds the next under the ones on screen.
    for n <- 1..22, do: item!(grain, "more-#{n}", nil)
    filter(view, %{"size" => "day"})
    assert view |> element("#lake-slice-name") |> render() =~ "UTC"
    assert length(shown(view)) == 24
    view |> element("#lake-more") |> render_click()
    assert length(shown(view)) == 25
    refute has_element?(view, "#lake-more")
  end

  test "the Lake searches by words and shows a dedicated empty state when nothing matches" do
    harbour = Ash.Seed.seed!(Stream, %{name: "Harbour", url: "https://harbour.example.com/feed"})
    grain = Ash.Seed.seed!(Stream, %{name: "Grain", url: "https://grain.example.com/feed"})

    strike = item!(harbour, "strike", :signal)
    wheat = item!(grain, "wheat", :fact)

    {:ok, view, _html} = live(visitor(), "/lake")
    assert shown(view) == [wheat.id, strike.id]

    filter(view, %{"q" => "wheat"})
    assert shown(view) == [wheat.id]
    assert counts(view).arrived == "1"

    filter(view, %{"q" => "unmatched-query-needle"})
    assert shown(view) == []
    assert has_element?(view, "#lake-empty")
    assert render(view) =~ "No matches"
    refute has_element?(view, "#lake-showcase")

    view |> element("#lake-clear-search") |> render_click()
    assert shown(view) == [wheat.id, strike.id]
  end

  test "the first public citation replaces previews on pages already open" do
    {owner, _account} = person()
    item = source(%{title: "A dispatch record"})
    chain = chain!(owner)
    evidence!(chain.id, owner, %{sources: [item]})

    pages =
      for {route, rows} <- [lake: "#lake-items", feed: "#feed-items", explore: "#explore-chains"] do
        {:ok, page, _html} = live(visitor(), "/#{route}")
        assert has_element?(page, "##{route}-showcase")
        refute has_element?(page, rows)
        {page, rows}
      end

    {:ok, _public} = publish(chain.id, owner)

    for {page, rows} <- pages do
      render(page)
      assert has_element?(page, rows <> " > li")
      refute has_element?(page, "[data-showcase]")
    end
  end

  test "the Feed ranks by the people who placed each item, never a private chain, and takes a new label in place" do
    {owner, _account} = person()
    {other, _account} = person()
    strike = source(%{url: "https://harbour.example.com/strike", title: "Strike"})
    ships = source(%{url: "https://harbour.example.com/ships", title: "Ships"})

    # The owner places the ships on two chains, and the strike with someone else.
    first = public_chain!(owner, "First", [ships, strike])
    second = public_chain!(owner, "Second", [ships])
    others = public_chain!(other, "Other", [strike])
    hidden = chain!(other, %{title: "Private harbour diary"})
    evidence!(hidden.id, other, %{sources: [ships]})

    strike = Research.get_source_by_url!(strike.url)
    ships = Research.get_source_by_url!(ships.url)

    {:ok, view, html} = live(visitor(), "/feed")
    assert has_element?(view, "#feed-rule")
    assert shown(view, "feed") == [strike.id, ships.id]
    assert numbers(view, strike) == {2, 2}
    assert numbers(view, ships) == {1, 2}
    assert view |> element("#feed-#{ships.id}-origin") |> render() =~ "Saved link"
    assert has_element?(view, "#feed-#{strike.id}-chain-#{first.id}")
    assert has_element?(view, "#feed-#{strike.id}-chain-#{others.id}")
    assert has_element?(view, "#feed-#{ships.id}-chain-#{second.id}")
    refute html =~ hidden.title

    # A week holds the day; the week before holds none of it.
    filter(view, %{"size" => "week"}, "#feed-filters")
    assert shown(view, "feed") == [strike.id, ships.id]
    view |> element("#feed-slice-earlier") |> render_click()
    assert has_element?(view, "#feed-empty")
    view |> element("#feed-slice-later") |> render_click()

    # Jev labels the strike once its page is read, while the page is open, and it
    # shows with its reason.
    assert has_element?(view, ~s(#feed-#{strike.id}-label[data-label-state="waiting"]))
    Ash.Seed.update!(strike, %{fetch_state: :retrieved, read_at: DateTime.utc_now(), excerpt: "The strike ended."})
    AshOban.Test.schedule_and_run_triggers({Source, :label})
    render(view)
    assert has_element?(view, ~s(#feed-#{strike.id}-label[data-label="fact"][data-reason="event"]))

    # The Edition: the same items in columns by label, each with its reason beside
    # it and its chains; the week on screen stays, and a private chain never shows.
    view |> form("#feed-switch", %{view: "edition"}) |> render_change()
    assert_patch(view, "/feed?view=edition")
    assert current_size(view, "#feed-filters") == "week"
    assert has_element?(view, "#feed-edition-fact #feed-#{strike.id}")
    assert has_element?(view, "#feed-edition-none #feed-#{ships.id}")
    assert has_element?(view, "#feed-#{strike.id}-label-reason")
    assert has_element?(view, "#feed-#{strike.id}-chain-#{others.id}")
    assert has_element?(view, "#feed-rule")
    refute render(view) =~ hidden.title
  end

  test "a signed-in person brings a link into the Lake; a visitor is not offered it" do
    {:ok, view, _html} = live(visitor(), "/lake")
    refute has_element?(view, "#lake-bring")

    # A link only the person's private chain cites is outside the Lake until brought.
    {person, account} = person()
    chain = chain!(person)
    cited = source()
    evidence!(chain.id, person, %{sources: [cited]})
    source = Research.get_source_by_url!(cited.url, actor: person)

    {:ok, view, _html} = live(signed_in(account), "/lake")
    assert shown(view) == []

    view |> form("#lake-bring", %{bring: %{url: "not a link"}}) |> render_submit()
    assert has_element?(view, "#lake-bring-url-errors p")
    refute has_element?(view, "#lake-brought")

    spelling = String.replace(cited.url, "https://news.", "HTTPS://NEWS.") <> "?utm_source=feed"
    view |> form("#lake-bring", %{bring: %{url: spelling}}) |> render_submit()
    assert has_element?(view, ~s(#lake-brought a[href="/sources/#{source.id}"]))
    assert shown(view) == [source.id]
    assert counts(view).arrived == "1"

    # Brought again: the same item, still once.
    view |> form("#lake-bring", %{bring: %{url: cited.url}}) |> render_submit()
    assert has_element?(view, ~s(#lake-brought a[href="/sources/#{source.id}"]))
    assert shown(view) == [source.id]

    {:ok, view, _html} = live(visitor(), "/lake")
    assert shown(view) == [source.id]
  end

  test "an admin reads what Jev's answers cost today, the ones with no label included" do
    {conn, _account} = admin()
    stream = Ash.Seed.seed!(Stream, %{name: "Harbour", url: "https://harbour.example.com/feed"})

    for {slug, label, outcome} <- [
          {"one", :fact, :labelled},
          {"two", :hype, :labelled},
          {"unclear", nil, :no_label}
        ] do
      item = item!(stream, slug, label)

      Ash.Seed.seed!(LabelAnswer, %{
        source_id: item.id,
        model: "jev-test",
        version: 1,
        cost_usd: Decimal.new("0.0001"),
        outcome: outcome
      })
    end

    {:ok, view, _html} = live(conn, "/admin/streams")
    assert view |> element("#streams-jev-today") |> render() =~ "$0.0003"
  end

  test "an admin adds a Stream, sees a bad address refused, and pauses, resumes and removes one" do
    {conn, account} = admin()

    failed =
      Ash.Seed.seed!(Stream, %{
        name: "Desk",
        url: "https://desk.example.com/feed",
        state: :paused,
        failure: :not_a_feed
      })

    {:ok, view, _html} = live(conn, "/admin/streams")
    assert view |> element("#stream-#{failed.id}-failure") |> render() =~ "The address isn’t a feed."
    assert view |> element("#stream-#{failed.id}-collected") |> render() =~ "Not yet"
    assert has_element?(view, "#stream-#{failed.id}-resume")

    # An address that isn't secure is refused beside its box, and nothing is added.
    view |> form("#streams-form", form: %{name: "Wire", url: "http://wire.example.com/feed"}) |> render_submit()
    assert view |> element("#streams-url-errors") |> render() =~ "<p>"
    assert [_one] = Research.list_streams!(actor: admin_actor(account))

    view |> form("#streams-form", form: %{name: "Wire", url: "https://wire.example.com/feed"}) |> render_submit()
    [wire] = Research.list_streams!(actor: admin_actor(account)) |> Enum.filter(&(&1.name == "Wire"))
    assert view |> element("#stream-#{wire.id}-state") |> render() =~ "Active"
    assert view |> element("#stream-#{wire.id}-items") |> render() =~ "0"

    view |> element("#stream-#{wire.id}-pause") |> render_click()
    assert view |> element("#stream-#{wire.id}-state") |> render() =~ "Paused"
    view |> element("#stream-#{wire.id}-resume") |> render_click()
    assert view |> element("#stream-#{wire.id}-state") |> render() =~ "Active"
    view |> element("#stream-#{wire.id}-remove") |> render_click()
    refute has_element?(view, "#stream-#{wire.id}")
    assert has_element?(view, "#stream-#{failed.id}")
  end

  defp item!(stream, slug, label) do
    item =
      Research.collect_source!(
        %{
          url: "https://#{String.downcase(stream.name)}.example.com/#{slug}",
          title: "Item #{slug}",
          publisher: stream.name,
          summary: "What the feed says of #{slug}.",
          stream_id: stream.id
        },
        actor: %System{}
      )

    if label do
      Repo.query!(
        """
        UPDATE chainagent_app.research_sources
        SET label = $2, label_reason = $3, label_version = 1, label_basis = 'feed',
            label_model = 'jev-test', labelled_at = now(), label_asked_at = now()
        WHERE id = $1
        """,
        [Ecto.UUID.dump!(item.id), Atom.to_string(label), Map.fetch!(@reasons, label)]
      )
    end

    item
  end

  defp public_chain!(owner, title, sources) do
    chain = chain!(owner, %{title: title})
    evidence!(chain.id, owner, %{sources: sources})
    {:ok, chain} = publish(chain.id, owner)
    chain
  end

  defp filter(view, params, form \\ "#lake-filters") do
    params = Map.merge(%{"size" => current_size(view, form), "label" => "all", "stream" => ""}, params)
    view |> element(form) |> render_change(params)
  end

  defp current_size(view, form) do
    [size] =
      view
      |> element(form)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s(input[name="size"][checked]))
      |> LazyHTML.attribute("value")

    size
  end

  defp shown(view, page \\ "lake") do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("##{page}-items > li")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "#{page}-", ""))
  end

  # The Feed's two numbers for an item: the people who placed it, and the public chains.
  defp numbers(view, item) do
    for name <- ["people", "chains"] do
      text = view |> element("#feed-#{item.id}-#{name}") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()
      [figure] = Regex.run(~r/\d+/, text)
      String.to_integer(figure)
    end
    |> List.to_tuple()
  end

  defp counts(view) do
    for name <- [:arrived, :hype, :fact, :signal], into: %{} do
      {name, view |> element("#lake-count-#{name}") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()}
    end
  end

  defp admin do
    did = "did:privy:lake-admin-" <> Ecto.UUID.generate()
    wallet = "0x" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)
    account = Accounts.register_verified!(did, wallet, [wallet], actor: %System{})

    for app <- [:chainagent, :regent_agents], do: restore(app, :admins, [did])

    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    {Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim)), account}
  end

  defp admin_actor(account), do: %RegentAgents.Person{privy_user_id: account.privy_user_id, role: :admin}

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
