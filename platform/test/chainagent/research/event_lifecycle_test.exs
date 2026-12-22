defmodule Chainagent.Research.EventLifecycleTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Autotake, Repo, Research}
  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System

  alias Chainagent.Research.{
    AlertEvaluator,
    DailyBrief,
    FeaturedReports,
    Forecasts,
    LiveQuotes,
    Polymarket,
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
