defmodule Chainagent.Research.EventLifecycleTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Autotake, Repo, Research}
  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.{Human, System}

  alias Chainagent.Research.{
    AlertEvaluator,
    Chain,
    DailyBrief,
    DailySweep,
    FeaturedReports,
    Forecasts,
    LiveQuotes,
    Polymarket,
    Refused,
    StrategyDesk
  }

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    LiveQuotes.clear()

    on_exit(fn ->
      LiveQuotes.clear()
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  describe "FeaturedReports lifecycle, driver classification, and cutoff safety" do
    test "closes Avengers: Doomsday after Dec 20, handles unknown IDs safely, and classifies China Box Office as Overseas" do
      film_id = "8823e278-ede7-44b6-aabe-ec5811bed75d"
      fed_id = "a582234c-ea36-45d9-a45e-889e86114ed9"

      assert FeaturedReports.closes_on(film_id) == ~D[2026-12-20]
      refute FeaturedReports.closed?(film_id, ~D[2026-12-20])
      assert FeaturedReports.closed?(film_id, ~D[2026-12-21])
      assert FeaturedReports.status(film_id, nil, ~D[2026-12-21]) == :awaiting_result
      assert FeaturedReports.deadline_label(film_id, nil, ~D[2026-12-21]) =~ "Closed 20 Dec"

      refute FeaturedReports.closed?(fed_id, ~D[2026-12-21])
      assert FeaturedReports.status(fed_id, nil, ~D[2026-12-21]) == :open
      assert FeaturedReports.deadline_label(fed_id, nil, ~D[2026-12-21]) =~ "Closes 27 Jan"

      # Never crashes on unknown IDs and respects ended markets on chain structs.
      refute FeaturedReports.closed?(Ecto.UUID.generate(), ~D[2026-12-21])
      assert FeaturedReports.closed?(%{id: Ecto.UUID.generate(), market: %{state: :ended}})

      # Foreign box office territories must land under Overseas, never Domestic gross.
      assert FeaturedReports.factor(
               :film,
               "China Box Office: 'Avengers: Doomsday' Storms to $119 Million Debut"
             ) == "Overseas"

      assert FeaturedReports.factor(
               :film,
               "UK Box Office: 'Avengers: Doomsday' Opens Strong"
             ) == "Overseas"

      assert FeaturedReports.factor(
               :film,
               "US Domestic Opening Weekend Box Office Hits $174M"
             ) == "Domestic gross"
    end

    test "excludes feed reports published after a question's resolution timestamp" do
      film_id = "8823e278-ede7-44b6-aabe-ec5811bed75d"
      known_at = ~U[2026-12-20 18:00:00Z]

      chain = %{id: film_id, visibility: :public, nodes: []}

      pre_report = %{
        id: Ecto.UUID.generate(),
        title: "Box Office: Doomsday previews reach $72M",
        published_at: ~U[2026-12-18 14:00:00Z],
        published_on: ~D[2026-12-18]
      }

      post_report = %{
        id: Ecto.UUID.generate(),
        title: "China Box Office: Doomsday $119M Monday wrap",
        published_at: ~U[2026-12-21 08:00:00Z],
        published_on: ~D[2026-12-21]
      }

      kept =
        FeaturedReports.for_chain(
          chain,
          %{film: [pre_report, post_report]},
          %{outcome: :no, known_at: known_at}
        )

      assert Enum.map(kept, & &1.id) == [pre_report.id]
    end
  end

  describe "Resolved prediction scorecard, pre-result freeze, and Pulse home rotation" do
    test "scores accurate vs inaccurate sources, freezes pre-result forecast, rotates closed question off slot #1 while keeping it visible" do
      {alice, alice_account} = person()

      # 1. Create a public prediction chain that will resolve NO, plus an active open prediction chain.
      closed_chain =
        chain!(alice, %{
          title: "Avengers Opening",
          claim: "Will Avengers: Doomsday earn at least $400 million domestically?",
          mode: :prediction
        })

      src_accurate =
        Research.collect_source!(
          %{
            url: "https://variety.com/2026/film/doomsday-sunday-drop",
            title: "Box Office: Avengers Doomsday domestic weekend falls far short of $400M",
            publisher: "Variety",
            summary: "Sunday estimates put domestic opening well below $400M.",
            published_at: ~U[2026-12-20 12:00:00Z]
          },
          actor: %System{}
        )

      src_missed =
        Research.collect_source!(
          %{
            url: "https://deadline.com/2026/12/doomsday-previews-72m",
            title: "US previews top $72M in early estimates",
            publisher: "Deadline",
            summary: "Thursday previews set brisk early pace.",
            published_at: ~U[2026-12-17 15:00:00Z]
          },
          actor: %System{}
        )

      src_neutral =
        Research.collect_source!(
          %{
            url: "https://the-numbers.com/news/doomsday-theaters",
            title: "Theaters book 4,020 locations",
            publisher: "The Numbers",
            summary: "Wide domestic release footprint.",
            published_at: ~U[2026-12-17 10:00:00Z]
          },
          actor: %System{}
        )

      src_after =
        Research.collect_source!(
          %{
            url: "https://variety.com/2026/film/doomsday-monday-final",
            title: "Monday box office actuals confirm miss",
            publisher: "Variety",
            summary: "Official actuals confirm domestic opening under $400M.",
            published_at: ~U[2026-12-21 15:00:00Z]
          },
          actor: %System{}
        )

      _ =
        node!(closed_chain.id, alice, %{
          kind: :evidence,
          title: src_missed.title,
          event_on: ~D[2026-12-17],
          sources: [%{url: src_missed.url, title: src_missed.title, publisher: "Deadline"}]
        })

      _ =
        node!(closed_chain.id, alice, %{
          kind: :evidence,
          title: src_accurate.title,
          event_on: ~D[2026-12-20],
          sources: [%{url: src_accurate.url, title: src_accurate.title, publisher: "Variety"}]
        })

      {:ok, closed_chain} =
        Research.publish_chain(
          closed_chain.id,
          %{expected_revision: revision(closed_chain.id), reason: "Publish"},
          actor: alice
        )

      # Record agent forecasts BEFORE resolving (Direct policy).
      {:ok, f1} =
        Research.record_forecast(
          %{
            chain_id: closed_chain.id,
            claim_revision: closed_chain.claim_revision,
            agent: :direct,
            step: 1,
            model: "test-model",
            source_id: src_neutral.id,
            inputs: [src_neutral.id],
            title: src_neutral.title,
            previous: 50,
            yes: 50,
            reason: "Theater count alone does not move attendance."
          },
          actor: %System{}
        )

      {:ok, f2} =
        Research.record_forecast(
          %{
            chain_id: closed_chain.id,
            claim_revision: closed_chain.claim_revision,
            agent: :direct,
            step: 2,
            model: "test-model",
            source_id: src_missed.id,
            inputs: [src_missed.id],
            title: src_missed.title,
            previous: 50,
            yes: 58,
            reason: "Early previews pointed toward higher domestic turnout."
          },
          actor: %System{}
        )

      {:ok, f3} =
        Research.record_forecast(
          %{
            chain_id: closed_chain.id,
            claim_revision: closed_chain.claim_revision,
            agent: :direct,
            step: 3,
            model: "test-model",
            source_id: src_accurate.id,
            inputs: [src_accurate.id],
            title: src_accurate.title,
            previous: 58,
            yes: 35,
            reason: "Weekend receipts came in well below the $400M pace."
          },
          actor: %System{}
        )

      # Simulate a late step inserted AFTER the result became public (known_at).
      {:ok, f4} =
        Research.record_forecast(
          %{
            chain_id: closed_chain.id,
            claim_revision: closed_chain.claim_revision,
            agent: :direct,
            step: 4,
            model: "test-model",
            source_id: src_after.id,
            inputs: [src_after.id],
            title: src_after.title,
            previous: 35,
            yes: 2,
            reason: "Monday actuals confirmed it missed."
          },
          actor: %System{}
        )

      # Set explicit timestamps so f1..f3 precede known_at and f4 follows known_at.
      known_at = DateTime.add(DateTime.utc_now(), -60, :second)
      before_1 = DateTime.add(known_at, -3600, :second)
      before_2 = DateTime.add(known_at, -2400, :second)
      before_3 = DateTime.add(known_at, -1200, :second)
      after_4 = DateTime.add(known_at, 30, :second)

      Repo.query!("UPDATE chainagent_app.research_forecasts SET inserted_at = $1 WHERE id = $2", [
        before_1,
        Ecto.UUID.dump!(f1.id)
      ])

      Repo.query!("UPDATE chainagent_app.research_forecasts SET inserted_at = $1 WHERE id = $2", [
        before_2,
        Ecto.UUID.dump!(f2.id)
      ])

      Repo.query!("UPDATE chainagent_app.research_forecasts SET inserted_at = $1 WHERE id = $2", [
        before_3,
        Ecto.UUID.dump!(f3.id)
      ])

      Repo.query!("UPDATE chainagent_app.research_forecasts SET inserted_at = $1 WHERE id = $2", [
        after_4,
        Ecto.UUID.dump!(f4.id)
      ])

      # Owner resolves the public :prediction chain as NO!
      {:ok, _resolution} =
        Research.resolve_question(
          %{
            chain_id: closed_chain.id,
            claim_revision: closed_chain.claim_revision,
            outcome: :no,
            known_at: known_at,
            url: "https://variety.com/2026/film/doomsday-sunday-drop"
          },
          actor: alice
        )

      # Verify Forecasts.plot freezes at pre-result reading (35%, NOT post-result 2%!)
      {:ok, data} = Forecasts.read([closed_chain.id])

      {:ok, loaded_closed} =
        Research.get_chain(closed_chain.id, actor: nil, load: [nodes: [citations: :source]])

      plot = Forecasts.plot(data, loaded_closed, nil)
      direct = Enum.find(plot.agents, &(&1.key == :direct))

      assert plot.closed == true
      assert plot.result == :no
      assert direct.yes == 35
      assert direct.right_call == true
      assert direct.changes[src_accurate.id].verdict == "accurate"
      assert direct.changes[src_missed.id].verdict == "inaccurate"
      assert direct.changes[src_neutral.id].verdict == "neutral"
      assert direct.changes[src_after.id].verdict == "after_result"

      # Verify source scorecard buckets and publisher accuracy rollup.
      scorecard = Forecasts.source_scorecard(data, loaded_closed)
      assert scorecard.outcome == :no
      assert Enum.map(scorecard.accurate, & &1.source_id) == [src_accurate.id]
      assert Enum.map(scorecard.inaccurate, & &1.source_id) == [src_missed.id]
      assert Enum.map(scorecard.neutral, & &1.source_id) == [src_neutral.id]
      assert Enum.map(scorecard.after_result, & &1.source_id) == [src_after.id]

      variety_row = Enum.find(scorecard.publishers, &(&1.publisher == "Variety"))
      deadline_row = Enum.find(scorecard.publishers, &(&1.publisher == "Deadline"))
      assert variety_row.accurate == 1
      assert variety_row.net_toward_truth == 23
      assert deadline_row.inaccurate == 1
      assert deadline_row.net_toward_truth == -8

      # Verify /chains/:id renders the Source Accuracy Scorecard cleanly!
      {:ok, chain_view, chain_html} = live(visitor(), "/chains/#{closed_chain.id}")
      assert has_element?(chain_view, "#fc-scorecard")
      assert chain_html =~ "Pointed toward No (Accurate)"
      assert chain_html =~ "Pointed away from No (Inaccurate)"
      assert chain_html =~ "Publisher accuracy"
      assert chain_html =~ "Variety"
      assert chain_html =~ "Deadline"
      assert chain_html =~ "35% Yes"
      assert chain_html =~ "Right call"

      # 2. Publish a fresh OPEN prediction chain and verify Pulse home auto-rotates!
      open_chain =
        chain!(alice, %{
          title: "Fed Rate Hold",
          claim: "Will the Federal Reserve hold rates unchanged in January 2027?",
          mode: :prediction
        })

      _ =
        evidence!(open_chain.id, alice, %{
          title: "FOMC signals patience",
          event_on: ~D[2026-12-20]
        })

      {:ok, open_chain} =
        Research.publish_chain(
          open_chain.id,
          %{expected_revision: revision(open_chain.id), reason: "Publish"},
          actor: alice
        )

      # Leading home page prediction MUST be the active open_chain, while closed_chain stays visible!
      assert ChainagentWeb.PulseLive.featured_path() == "/chains/#{open_chain.id}"

      {:ok, pulse_view, pulse_html} = live(signed_in(alice_account), "/")
      assert has_element?(pulse_view, ~s(#pulse-hero-map[data-hero="#{open_chain.id}"]))
      assert has_element?(pulse_view, "#pulse-closed-questions")
      assert has_element?(pulse_view, ~s(#pulse-closed-questions #choice-#{closed_chain.id}))
      assert pulse_html =~ "Resolved No"
      assert pulse_html =~ "View source scorecard"
    end
  end

  describe "Site-wide time and lifecycle bug fixes" do
    test "Polymarket.ended?/2 detects closed and past-endDate markets and AlertEvaluator skips closed markets" do
      {alice, _account} = person()
      now = ~U[2026-12-21 12:00:00Z]

      assert Polymarket.ended?(%{closed: true, ends_at: nil}, now)
      assert Polymarket.ended?(%{closed: false, ends_at: ~U[2026-12-20 23:59:59Z]}, now)
      refute Polymarket.ended?(%{closed: false, ends_at: ~U[2026-12-31 23:59:59Z]}, now)

      # Closed Polymarket market at 99% should NOT keep triggering price_above alerts.
      LiveQuotes.put_cache(:pm_movers, [
        %{
          slug: "avengers-doomsday-400m",
          venue: :polymarket,
          unit: :percent,
          name: "Will Avengers: Doomsday earn $400M?",
          outcome: "Yes",
          price: Decimal.new("99.0"),
          change_24h_pts: 45.0,
          volume_24h_usd: 500_000.0,
          ends_at: ~U[2026-12-20 23:59:59Z],
          closed: true,
          url: "https://polymarket.com/market/avengers-doomsday-400m"
        }
      ])

      {:ok, rule} =
        Research.create_alert_rule(
          %{
            name: "Avengers high alert",
            kind: :price_above,
            venue: :polymarket,
            symbol: "avengers-doomsday-400m",
            threshold: Decimal.new("80")
          },
          actor: alice
        )

      assert AlertEvaluator.evaluate_rule(rule, now) == :ok
      assert LiveQuotes.pulse([]).polymarket == []
    end

    test "StrategyDesk hydrates live Polymarket odds via name/price, skips ended markets, and surfaces Take forecast status" do
      LiveQuotes.put_cache(:pm_movers, [
        %{
          slug: "ecb-hike-feb",
          venue: :polymarket,
          unit: :percent,
          name: "ECB hikes rate 25bps in February?",
          outcome: "Yes",
          price: Decimal.new("27.5"),
          change_24h_pts: 6.2,
          volume_24h_usd: 420_000.0,
          ends_at: DateTime.add(DateTime.utc_now(), 30 * 86_400, :second),
          closed: false,
          url: "https://polymarket.com/market/ecb-hike-feb"
        }
      ])

      thesis = StrategyDesk.fetch_thesis("ecb-hike-gold-short-crypto")
      assert thesis.signal.odds_pct == 27.5
      assert thesis.signal.status == "Open"
      assert thesis.signal.url == "https://polymarket.com/market/ecb-hike-feb"

      past_take = %{
        id: Ecto.UUID.generate(),
        title: "Expired BTC call",
        description: "BTC hits $150k before yesterday.",
        category: "crypto",
        forecast_date: Date.add(Date.utc_today(), -2),
        forecast_outcome: :pending,
        strategies: []
      }

      adapted = StrategyDesk.from_take(past_take)
      assert adapted.signal.status == "Past target"
      assert adapted.signal.ends_label =~ "Ended"
    end

    test "TakeLive flags past-target-date Takes and lets owner resolve the forecast outcome" do
      {alice, alice_account} = person()

      {:ok, take} =
        Autotake.create_take(
          %{
            title: "Box office target thesis",
            description: "Opening weekend domestic receipts stay under $400M.",
            forecast_value: "Under $400M",
            forecast_date: Date.add(Date.utc_today(), -1),
            forecast_confidence: 70,
            category: "macro"
          },
          actor: alice
        )

      {:ok, take} = Autotake.publish_take(take, actor: alice)

      {:ok, view, html} = live(signed_in(alice_account), "/takes/#{take.id}")
      assert has_element?(view, "#take-forecast-past-due")
      assert html =~ "Past target date"
      assert has_element?(view, "#take-resolve-form")

      view
      |> form("#take-resolve-form", %{
        "forecast_outcome" => "confirmed",
        "forecast_resolved_value" => "Opened below $400M domestic"
      })
      |> render_submit()

      {:ok, updated} = Autotake.get_take(take.id, actor: alice)
      assert updated.forecast_outcome == :confirmed
      assert updated.forecast_resolved_value == "Opened below $400M domestic"

      {:ok, resolved_view, resolved_html} = live(signed_in(alice_account), "/takes/#{take.id}")
      assert has_element?(resolved_view, "#take-forecast-outcome")
      assert resolved_html =~ "Confirmed"
      assert resolved_html =~ "Opened below $400M domestic"
      refute has_element?(resolved_view, "#take-resolve-form")
    end

    test "DailyBrief excludes stale archival articles from the breaking Daily Signals window" do
      now = DateTime.utc_now()
      archival_pub = DateTime.add(now, -60 * 86_400, :second)

      {:ok, old_src} =
        Research.collect_source(
          %{
            url: "https://example.com/archive-2026-story",
            title: "Archival 60-day-old report imported today",
            publisher: "Archive Wire",
            summary: "Historical context imported into Lake.",
            published_at: archival_pub
          },
          actor: %System{}
        )

      {:ok, fresh_src} =
        Research.collect_source(
          %{
            url: "https://example.com/fresh-2026-story",
            title: "Fresh central bank liquidity statement today",
            publisher: "Macro Wire",
            summary: "Published today.",
            published_at: now
          },
          actor: %System{}
        )

      {:ok, events} = DailyBrief.ranked(now: now)
      ids = Enum.map(events, & &1.id)

      assert fresh_src.id in ids
      refute old_src.id in ids
    end

    test "MarketLive renders Ended and closing status when ends_at is in the past" do
      past_end = DateTime.add(DateTime.utc_now(), -3600, :second)

      market =
        Repo.insert!(%Chainagent.Research.Market{
          id: Ecto.UUID.generate(),
          venue: :polymarket,
          slug: "avengers-test-ended-market",
          name: "Will Avengers open above $400M?",
          url: "https://polymarket.com/market/avengers-test-ended-market",
          outcome: "Yes",
          token: "tok-avengers-ended",
          unit: :percent,
          ends_at: past_end,
          state: :active
        })

      {:ok, view, html} = live(visitor(), "/markets/#{market.id}")
      assert has_element?(view, "#market-state-closing", "Past end time")
      assert html =~ "<dt>Ended</dt>"
      refute html =~ "<dt>Ends</dt>"
    end
  end

  describe "Polymarket source continuous refresh until closed & SourceLive status" do
    test "refreshes open Polymarket sources on sweep, finalizes once closed, and stops updating afterward" do
      slug = "will-test-catalyst-hit-target"
      day1_url = "https://polymarket.com/market/#{slug}?day=2026-12-19"
      day2_url = "https://polymarket.com/market/#{slug}?day=2026-12-20"
      plain_url = "https://polymarket.com/market/#{slug}"
      now_open = ~U[2026-12-21 10:00:00Z]

      {:ok, day1} =
        Research.collect_source(
          %{
            url: day1_url,
            title: "Polymarket: Will test catalyst hit target? at Yes 40%",
            publisher: "Polymarket",
            summary:
              "Live Polymarket market odds: Yes 40%, 24h volume $0.20M, 24h shift +2.0 percentage points.",
            published_at: ~U[2026-12-19 10:00:00Z]
          },
          actor: %System{}
        )

      {:ok, day2} =
        Research.collect_source(
          %{
            url: day2_url,
            title: "Polymarket: Will test catalyst hit target? at Yes 52%",
            publisher: "Polymarket",
            summary:
              "Live Polymarket market odds: Yes 52%, 24h volume $0.30M, 24h shift +12.0 percentage points.",
            published_at: ~U[2026-12-20 10:00:00Z]
          },
          actor: %System{}
        )

      {:ok, plain} =
        Research.collect_source(
          %{
            url: plain_url,
            title: "Polymarket: Will test catalyst hit target? at Yes 52%",
            publisher: "Polymarket",
            summary:
              "Live Polymarket market odds: Yes 52%, 24h volume $0.30M, 24h shift +12.0 percentage points.",
            published_at: ~U[2026-12-20 10:00:00Z]
          },
          actor: %System{}
        )

      open_quote = %{
        slug: slug,
        venue: :polymarket,
        unit: :percent,
        name: "Will test catalyst hit target?",
        outcome: "Yes",
        price: Decimal.new("68.00"),
        change_24h_pts: 16.0,
        volume_24h_usd: 450_000.0,
        ends_at: ~U[2026-12-25 23:59:59Z],
        closed: false,
        url: plain_url
      }

      # Sweep 1 (market open): updates plain link + creates/updates today's ?day=2026-12-21 snapshot,
      # leaving earlier historical ?day=2026-12-19 and ?day=2026-12-20 prices intact.
      assert DailySweep.refresh_open_polymarket_sources(now_open, %{slug => open_quote}) >= 2

      {:ok, plain_after} = Research.get_source(plain.id, actor: %System{})
      assert plain_after.fetch_state == :retrieved
      assert plain_after.title =~ "Yes 68%"
      assert plain_after.summary =~ "Polymarket market odds: Yes 68%"

      {:ok, today_snap} =
        Research.get_source_by_url("https://polymarket.com/market/#{slug}?day=2026-12-21",
          actor: %System{}
        )

      assert today_snap != nil
      assert today_snap.fetch_state == :retrieved
      assert today_snap.summary =~ "Yes 68%"

      {:ok, day1_unchanged} = Research.get_source(day1.id, actor: %System{})
      assert day1_unchanged.summary =~ "Yes 40%"

      {:ok, day2_unchanged} = Research.get_source(day2.id, actor: %System{})
      assert day2_unchanged.summary =~ "Yes 52%"

      # Sweep 2 (market closes): finalizes plain link and latest ?day=2026-12-21 snapshot,
      # keeps historical day1/day2 prices untouched.
      closed_quote = %{
        open_quote
        | price: Decimal.new("0.00"),
          change_24h_pts: -68.0,
          closed: true,
          ends_at: ~U[2026-12-21 12:00:00Z]
      }

      now_closed = ~U[2026-12-21 14:00:00Z]
      assert DailySweep.refresh_open_polymarket_sources(now_closed, %{slug => closed_quote}) == 2

      {:ok, plain_closed} = Research.get_source(plain.id, actor: %System{})
      assert plain_closed.title =~ "Polymarket (Closed)"
      assert plain_closed.title =~ "Final Yes 0%"
      assert plain_closed.summary =~ "Closed Polymarket final market odds: Yes 0%"

      {:ok, latest_closed} = Research.get_source(today_snap.id, actor: %System{})
      assert latest_closed.summary =~ "Closed Polymarket final market odds: Yes 0%"

      {:ok, day1_still_historical} = Research.get_source(day1.id, actor: %System{})
      assert day1_still_historical.summary =~ "Yes 40%"

      # Sweep 3 (after close): slug is already finalized, so no further updates run.
      assert DailySweep.refresh_open_polymarket_sources(now_closed, %{slug => closed_quote}) == 0
    end

    test "Polymarket.live_quote/1 and market/1 fall back to closed=true when Gamma hides a closed contract" do
      defmodule ClosedGammaStub do
        def request(:get, url, _opts) do
          cond do
            String.ends_with?(url, "?slug=closed-avengers-test") ->
              {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: "[]"}}

            String.contains?(url, "slug=closed-avengers-test") and
                String.contains?(url, "closed=true") ->
              body =
                Jason.encode!([
                  %{
                    "slug" => "closed-avengers-test",
                    "question" => "Will Avengers pass $400M?",
                    "outcomes" => Jason.encode!(["Yes", "No"]),
                    "outcomePrices" => Jason.encode!(["0", "1"]),
                    "clobTokenIds" => Jason.encode!(["tok1", "tok2"]),
                    "closed" => true,
                    "endDate" => "2026-12-20T12:00:00Z",
                    "oneDayPriceChange" => -0.01,
                    "volume24hr" => 42_000.0
                  }
                ])

              {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: body}}

            true ->
              {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: "[]"}}
          end
        end
      end

      prev = Application.get_env(:regent_http, :public_client)
      Application.put_env(:regent_http, :public_client, ClosedGammaStub)
      on_exit(fn -> Application.put_env(:regent_http, :public_client, prev) end)

      assert {:ok, quote} = Polymarket.live_quote("closed-avengers-test")
      assert quote.closed == true
      assert Decimal.equal?(quote.price, Decimal.new("0.00"))
      assert Polymarket.ended?(quote)

      assert {:ok, m} = Polymarket.market("closed-avengers-test")
      assert m.closed == true
    end

    test "SourceLive displays live status for open Polymarket sources, final status once closed, and links related chains" do
      slug = "will-avengers-source-live-check"
      day1_url = "https://polymarket.com/market/#{slug}?day=2026-12-19"
      day2_url = "https://polymarket.com/market/#{slug}?day=2026-12-20"

      {actor, _owner} = person()

      chain =
        chain!(actor, %{
          mode: :prediction,
          title: "Avengers box office check",
          claim: "Will Avengers pass $400M domestically?"
        })

      _ =
        node!(chain.id, actor, %{
          kind: :evidence,
          title: "Early Polymarket odds",
          event_on: ~D[2026-12-19],
          sources: [%{url: day1_url, title: "Early Polymarket odds", publisher: "Polymarket"}]
        })

      {:ok, pub_chain} =
        Research.publish_chain(
          chain,
          %{expected_revision: revision(chain.id)},
          actor: actor
        )

      {:ok, day2_src} =
        Research.collect_source(
          %{
            url: day2_url,
            title: "Polymarket: Will Avengers pass $400M? at Yes 1%",
            publisher: "Polymarket",
            summary:
              "Live Polymarket market odds: Yes 1%, 24h volume $0.15M, 24h shift -5.5 percentage points.",
            published_at: ~U[2026-12-20 12:00:00Z]
          },
          actor: %System{}
        )

      LiveQuotes.put_cache({:pm_slug, slug}, %{
        slug: slug,
        venue: :polymarket,
        unit: :percent,
        name: "Will Avengers pass $400M?",
        outcome: "Yes",
        price: Decimal.new("42.00"),
        change_24h_pts: 4.5,
        volume_24h_usd: 250_000.0,
        ends_at: DateTime.add(DateTime.utc_now(), 86_400, :second),
        closed: false,
        url: "https://polymarket.com/market/#{slug}"
      })

      {:ok, view_open, html_open} = live(visitor(), "/sources/#{day2_src.id}")
      assert has_element?(view_open, "#source-polymarket-status")
      assert has_element?(view_open, "#source-pm-state", "Open · updates until closed")
      assert html_open =~ "Yes 42%"
      assert has_element?(view_open, "#source-related-chains")
      assert html_open =~ pub_chain.title

      LiveQuotes.put_cache({:pm_slug, slug}, %{
        slug: slug,
        venue: :polymarket,
        unit: :percent,
        name: "Will Avengers pass $400M?",
        outcome: "Yes",
        price: Decimal.new("0.00"),
        change_24h_pts: -42.0,
        volume_24h_usd: 150_000.0,
        ends_at: DateTime.add(DateTime.utc_now(), -3_600, :second),
        closed: true,
        url: "https://polymarket.com/market/#{slug}"
      })

      {:ok, view_closed, html_closed} = live(visitor(), "/sources/#{day2_src.id}")
      assert has_element?(view_closed, "#source-pm-state", "Closed on Polymarket")
      assert html_closed =~ "odds are final and no longer updating"
    end
  end

  describe "Site-created public_good chains stay public automatically and cannot be made private" do
    test "regular users cannot set public_good, while site admins create auto-public chains that refuse unpublish" do
      {regular_actor, user} = person()

      assert {:error, _} =
               Research.create_chain(
                 %{
                   title: "User spoof attempt",
                   claim: "Non-admin should not set public_good.",
                   mode: :prediction,
                   public_good: true
                 },
                 actor: regular_actor
               )

      prev_admins = Application.get_env(:chainagent, :admins, [])
      Application.put_env(:chainagent, :admins, [user.privy_user_id | prev_admins])
      on_exit(fn -> Application.put_env(:chainagent, :admins, prev_admins) end)

      admin_actor = Human.for_account(user)
      assert admin_actor.admin? == true

      {:ok, pg_chain} =
        Research.create_chain(
          %{
            title: "Site opening-weekend prediction",
            claim: "Will the site-created film prediction stay public forever?",
            mode: :prediction,
            public_good: true
          },
          actor: admin_actor
        )

      assert pg_chain.public_good == true
      assert pg_chain.visibility == :public
      assert pg_chain.published_at != nil
      assert Chain.public_good?(pg_chain)

      # Attempting to unpublish is refused with :public_good_locked.
      assert {:error, error} =
               Research.unpublish_chain(pg_chain, %{expected_revision: pg_chain.revision},
                 actor: admin_actor
               )

      assert Enum.any?(Ash.Error.to_error_class(error).errors, fn
               %Refused{code: :public_good_locked} -> true
               _ -> false
             end)

      {:ok, reloaded} = Research.get_chain(pg_chain.id, actor: admin_actor)
      assert reloaded.visibility == :public

      # ChainEditLive hides Unpublish and shows Public good status on the Edit tab.
      {:ok, edit_view, _initial_html} = live(signed_in(user), "/app/chains/#{pg_chain.id}/edit")

      edit_html =
        edit_view |> form("#chain-studio-switch", %{"show" => "edit"}) |> render_change()

      assert has_element?(edit_view, "#chain-visibility-state", "Public good")
      assert has_element?(edit_view, "#chain-public-good-note", "Stays public automatically")
      refute has_element?(edit_view, "#chain-unpublish")
      assert edit_html =~ "Stays public automatically"

      # SemanticChain breadcrumb shows Public good.
      {:ok, _view, chain_html} = live(visitor(), "/chains/#{pg_chain.id}")
      assert chain_html =~ "Public good"

      # MyChainsLive shows the admin public_good checkbox.
      {:ok, my_view, _my_html} = live(signed_in(user), "/app/chains")
      assert has_element?(my_view, "#chain-new-public-good")
    end

    test "featured editorial question IDs (like Avengers) are always recognized as public goods and refuse unpublish" do
      film_id = "8823e278-ede7-44b6-aabe-ec5811bed75d"
      assert Chain.public_good?(film_id)

      {actor, owner} = person()

      now = DateTime.utc_now()

      film =
        Repo.insert!(%Chain{
          id: film_id,
          owner_id: owner.id,
          title: "Avengers: Doomsday opening weekend",
          claim: "Will Avengers: Doomsday earn at least $400 million domestically?",
          mode: :prediction,
          visibility: :public,
          public_good: false,
          published_at: now,
          revision: 1,
          claim_revision: 0,
          inserted_at: now,
          updated_at: now
        })

      assert {:error, error} =
               Research.unpublish_chain(film, %{expected_revision: 1}, actor: actor)

      assert Enum.any?(Ash.Error.to_error_class(error).errors, fn
               %Refused{code: :public_good_locked} -> true
               _ -> false
             end)
    end
  end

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
end
