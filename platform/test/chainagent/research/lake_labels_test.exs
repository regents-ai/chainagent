defmodule Chainagent.Research.LakeLabelsTest do
  # Invariant: Jev labels each Lake item once, Hype, Fact or Signal, with one reason:
  # - only an item in the Lake is asked about; one outside it waits until it
  #   enters, and is asked then;
  # - Jev is sent its public title, publisher and excerpt and nothing else, the
  #   excerpt being the page's once the site read it, else the feed's summary, and
  #   none for a link the site couldn't read; a link a person or agent cited or
  #   brought waits for its page to be read, a Stream's item does not;
  # - the label is kept with its reason, the question's version, what Jev read,
  #   the model and when, and an item labelled is never asked again;
  # - every answer Jev was billed for, labelled or not, adds what it cost to the
  #   admins' day total;
  # - an item is Waiting until it is asked, and Unlabelled when Jev gave no label;
  # - with no Jev key nothing is asked, and once there is one the sweep asks;
  # - past the site's daily number an item waits for the next day (UTC), and one
  #   Jev gave no label is asked again on a later day, never twice in one;
  # - however many run at once, the day's number is never passed.
  # Jev is `Jev` below, a local server; no test calls the real one.
  use ExUnit.Case, async: false
  use Oban.Testing, repo: Chainagent.Repo, prefix: "chainagent_app"

  import Chainagent.ResearchFixtures

  require Ash.Query

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System
  alias Chainagent.Research.{Lake, LakeLabels, Slice, Source}
  alias Chainagent.Research.Source.Workers.Label

  defmodule Jev do
    # Answers every question "signal_market_move", and an item titled "Unclear"
    # with no choice it was offered, telling the test what it was sent.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(test), do: test

    @impl true
    def call(conn, test) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      asked = JSON.decode!(body)
      send(test, {:jev, asked})

      choice = if asked["state"]["title"] == "Unclear", do: "maybe", else: "signal_market_move"

      answer = %{
        "model" => "jev-test",
        "answers" => %{
          "label" => %{"choice" => choice},
          "hype" => %{"choice" => "1"},
          "fact" => %{"choice" => "2"},
          "signal" => %{"choice" => "3"}
        },
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    jev =
      start_supervised!({Bandit, plug: {Jev, self()}, ip: :loopback, port: 0, startup_log: false})

    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)

    restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    restore(:regent_jev, :api_key, "test-key")
    restore(:chainagent, :lake_labels, Application.fetch_env!(:chainagent, :lake_labels))
    :ok
  end

  describe "one item" do
    setup do
      owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
      on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
      :ok
    end

    test "is asked once, with only its title, publisher and excerpt, and keeps its label and reason" do
      item = collect!("https://harbour.example.com/strike")
      assert get(item).label_state == :waiting
      spent = day_cost()

      sweep()

      assert_received {:jev, %{"state" => state, "model" => "~typesafe/jev-latest"} = asked}

      assert state == %{
               "title" => "Port strike ends",
               "publisher" => "Harbour Post",
               "excerpt" => "The strike ended at noon."
             }

      assert Enum.sort(Map.keys(asked["questions"])) == ["fact", "hype", "label", "signal"]
      assert map_size(asked["questions"]["label"]["criteria"]) == 9

      item = get(item)

      assert {item.label, item.label_reason, item.label_basis, item.label_model} ==
               {:signal, :market_move, :feed, "jev-test"}

      assert {item.hype_score, item.fact_score, item.signal_score, item.suspect_combo} ==
               {33, 67, 100, false}

      assert item.label_version == LakeLabels.version()
      assert Decimal.equal?(Decimal.sub(day_cost(), spent), "0.0001")
      assert item.labelled_at
      assert item.label_state == :labelled

      # Brought again, swept again or run again: never asked twice.
      collect!("https://harbour.example.com/strike")
      sweep()
      AshOban.run_trigger(item, :label)
      Oban.drain_queue(queue: :lake_labels)
      refute_received {:jev, _asked}
    end

    test "a page the site read is what Jev reads" do
      item = collect!("https://harbour.example.com/read")

      Ash.Seed.update!(item, %{
        fetch_state: :retrieved,
        read_at: DateTime.utc_now(),
        excerpt: "Dockers went back to work at noon."
      })

      sweep()

      assert_received {:jev, %{"state" => %{"excerpt" => "Dockers went back to work at noon."}}}
      assert get(item).label_basis == :page
    end

    test "only a Lake item is asked about, and one that enters the Lake later is asked then" do
      {someone, _account} = person()
      chain = chain!(someone)

      evidence!(chain.id, someone, %{
        sources: [%{url: "https://harbour.example.com/own", title: "My find"}]
      })

      saved = Research.get_source_by_url!("https://harbour.example.com/own", actor: someone)

      # On a private chain alone it stays out of the Lake, and Jev never hears of it.
      sweep()
      refute_received {:jev, _asked}
      assert get(saved).label_state == :private

      # Read, then published: it is in the Lake, and the next sweep asks.
      Ash.Seed.update!(saved, %{
        fetch_state: :unavailable,
        read_at: DateTime.utc_now(),
        unavailable_reason: :not_found
      })

      {:ok, _published} = publish(chain.id, someone)
      sweep()

      assert_received {:jev, %{"state" => state}}
      assert state == %{"title" => "My find", "publisher" => nil, "excerpt" => nil}
      assert {get(saved).label, get(saved).label_basis} == {:signal, :supplied}
    end

    test "a link a person brings waits for its page; a Stream's item with no summary is asked at once" do
      {someone, _account} = person()

      {:ok, brought} =
        Research.bring_link(%{url: "https://harbour.example.com/bare", title: "Ships sail"},
          actor: someone
        )

      sweep()
      refute_received {:jev, _asked}

      Ash.Seed.update!(brought, %{
        fetch_state: :retrieved,
        read_at: DateTime.utc_now(),
        excerpt: "The ships sailed."
      })

      sweep()
      assert_received {:jev, %{"state" => %{"excerpt" => "The ships sailed."}}}

      stream =
        Ash.Seed.seed!(Chainagent.Research.Stream, %{
          name: "Wire",
          url: "https://wire.example.com/feed"
        })

      wired = collect!("https://harbour.example.com/wired", %{summary: nil, stream_id: stream.id})
      sweep()

      assert_received {:jev, %{"state" => state}}

      assert state == %{
               "title" => "Port strike ends",
               "publisher" => "Harbour Post",
               "excerpt" => nil
             }

      assert get(wired).label_basis == :supplied
    end

    test "with no Jev key nothing is asked, and the sweep asks once there is one" do
      Application.delete_env(:regent_jev, :api_key)
      item = collect!("https://harbour.example.com/quiet")
      sweep()

      refute_received {:jev, _asked}
      item = get(item)
      assert {item.label, item.label_asked_at} == {nil, nil}
      assert item.label_state == :waiting

      Application.put_env(:regent_jev, :api_key, "test-key")
      sweep()
      assert_received {:jev, _asked}
      assert get(item).label == :signal
    end

    test "past the day's number an item waits for the next day, and is asked then" do
      cap(asked_today() + 1)
      first = collect!("https://harbour.example.com/first")
      second = collect!("https://harbour.example.com/second")

      assert %{snoozed: 1} = sweep()

      labels = Map.new([first, second], &{&1.id, get(&1).label})
      assert labels |> Map.values() |> Enum.sort() == [nil, :signal]

      # Waiting, by Oban's own clock, until the day turns, and still Waiting.
      tomorrow = DateTime.new!(Date.add(Date.utc_today(), 1), ~T[00:00:00])
      assert [waiting] = all_enqueued(worker: Label)
      assert DateTime.compare(waiting.scheduled_at, tomorrow) != :lt
      waiting_id = waiting.args["primary_key"]["id"]
      assert Map.fetch!(labels, waiting_id) == nil
      assert get(%{id: waiting_id}).label_state == :waiting

      # A later sweep queues it no second time.
      sweep()
      assert [_waiting] = all_enqueued(worker: Label)

      # The next day: the day's questions were yesterday's, and the wait is over.
      yesterday()
      assert %{success: 1} = Oban.drain_queue(queue: :lake_labels, with_scheduled: true)
      assert get(%{id: waiting_id}).label == :signal
    end

    test "an item Jev gave no label is Unlabelled, and is asked again on a later day" do
      item = collect!("https://harbour.example.com/unclear", %{title: "Unclear"})
      spent = day_cost()
      sweep()

      assert_received {:jev, _asked}
      item = get(item)
      assert {item.label, item.label_reason} == {nil, nil}
      assert Decimal.equal?(Decimal.sub(day_cost(), spent), "0.0001")
      assert item.label_asked_at
      assert item.label_state == :unlabelled

      # Not again the same day.
      sweep()
      refute_received {:jev, _asked}

      yesterday()
      sweep()
      assert_received {:jev, _asked}
    end

    test "an item whose question is out, or that Jev could not be reached about, is Waiting" do
      item = collect!("https://harbour.example.com/" <> Ecto.UUID.generate())

      # Its question taken, its answer not back yet.
      {:ok, asked} = Research.take_label_question(get(item), actor: %System{})
      assert asked.label_asked_at
      assert get(item).label_state == :waiting

      unreached = collect!("https://harbour.example.com/" <> Ecto.UUID.generate())
      restore(:regent_jev, :endpoint, "http://127.0.0.1:1/")
      sweep()

      refute_received {:jev, _asked}
      unreached = get(unreached)
      assert unreached.label_asked_at
      assert {unreached.label, unreached.label_state} == {nil, :waiting}
    end
  end

  describe "questions at once" do
    # The race needs separate connections that really commit.
    setup do
      Chainagent.RealCommits.start()
    end

    test "never pass the day's number" do
      cap(asked_today() + 2)

      items = for n <- 1..5, do: collect!("https://race.example.com/#{n}")
      Enum.each(items, &AshOban.run_trigger(&1, :label))
      jobs = all_enqueued(worker: Label)
      assert length(jobs) == 5

      jobs
      |> Task.async_stream(&Label.perform(%{&1 | attempt: 1}),
        max_concurrency: 3,
        timeout: 30_000
      )
      |> Enum.each(fn {:ok, _result} -> :ok end)

      ids = Enum.map(items, & &1.id)

      labelled =
        Source
        |> Ash.Query.filter(id in ^ids and not is_nil(label))
        |> Ash.count!(actor: %System{})

      assert labelled == 2
    end
  end

  # The label's scheduled sweep, then every question it queued.
  defp sweep, do: AshOban.Test.schedule_and_run_triggers({Source, :label})

  defp collect!(url, attrs \\ %{}) do
    %{
      url: url,
      title: "Port strike ends",
      publisher: "Harbour Post",
      summary: "The strike ended at noon."
    }
    |> Map.merge(attrs)
    |> Research.collect_source!(actor: %System{})
  end

  defp get(%{id: id}), do: Ash.get!(Source, id, actor: %System{})

  # Today's total of what Jev's answers cost, as an admin reads it.
  defp day_cost do
    did = "did:privy:jev-admin"
    restore(:regent_agents, :admins, [did])
    admin = %RegentAgents.Person{privy_user_id: did, role: :admin}
    {:ok, cost} = Lake.jev_cost(Slice.at(:day, DateTime.utc_now()), admin)
    cost
  end

  defp asked_today do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
    Source |> Ash.Query.filter(label_asked_at >= ^today) |> Ash.count!(actor: %System{})
  end

  # Every question asked today, asked a day earlier instead.
  defp yesterday do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])

    Source
    |> Ash.Query.filter(label_asked_at >= ^today)
    |> Ash.read!(actor: %System{})
    |> Enum.each(
      &Ash.Seed.update!(&1, %{label_asked_at: DateTime.add(&1.label_asked_at, -1, :day)})
    )
  end

  defp cap(daily) do
    settings = Application.fetch_env!(:chainagent, :lake_labels)
    Application.put_env(:chainagent, :lake_labels, Keyword.put(settings, :daily_questions, daily))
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
