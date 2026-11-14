defmodule Chainagent.Research.LakeLabelsTest do
  # Invariant: Jev labels every new Lake item once, Hype, Fact or Signal:
  # - the question is queued with the item, whoever brought it, and Jev is sent
  #   its title, publisher and summary and nothing else;
  # - the label is kept with the model that gave it and when, and an item
  #   brought, queued or run again is never asked twice;
  # - with no Jev key nothing is asked and the item shows no label;
  # - past the site's daily number of questions an item stays unlabelled and its
  #   question waits for the next day (UTC), and however many run at once the day's
  #   number is never passed.
  # Jev is `Jev` below, a local server; no test calls the real one.
  use ExUnit.Case, async: false
  use Oban.Testing, repo: Chainagent.Repo, prefix: "chainagent_app"

  import Chainagent.ResearchFixtures

  require Ash.Query

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System
  alias Chainagent.Research.Source
  alias Chainagent.Research.Source.Workers.Label

  defmodule Jev do
    # Answers every question "signal", telling the test what it was sent.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(test), do: test

    @impl true
    def call(conn, test) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:jev, JSON.decode!(body)})

      answer = %{
        "model" => "jev-test",
        "answers" => %{"label" => %{"choice" => "signal"}},
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    jev = start_supervised!({Bandit, plug: {Jev, self()}, ip: :loopback, port: 0, startup_log: false})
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

    test "is asked once, with only its title, publisher and summary, and keeps the label" do
      item = collect!("https://harbour.example.com/strike")

      assert [%{args: %{"primary_key" => %{"id" => id}}}] = all_enqueued(worker: Label)
      assert id == item.id
      assert %{success: 1} = Oban.drain_queue(queue: :lake_labels)

      assert_received {:jev, %{"state" => state, "model" => "~typesafe/jev-latest"} = asked}

      assert state == %{
               "title" => "Port strike ends",
               "publisher" => "Harbour Post",
               "summary" => "The strike ended at noon."
             }

      assert Map.keys(asked["questions"]) == ["label"]
      assert Map.keys(asked["questions"]["label"]["criteria"]) == ["fact", "hype", "signal"]

      item = Ash.get!(Source, item.id, actor: %System{})
      assert {item.label, item.label_model} == {:signal, "jev-test"}
      assert item.labelled_at

      # Brought again, queued again or run again: never asked twice.
      collect!("https://harbour.example.com/strike")
      AshOban.run_trigger(item, :label)
      Oban.drain_queue(queue: :lake_labels)
      refute_received {:jev, _asked}
    end

    test "a link a person saves is asked about too, with what it has" do
      {someone, _account} = person()

      Research.find_or_create_source!(%{url: "https://harbour.example.com/own", title: "My find"},
        actor: someone
      )

      assert %{success: 1} = Oban.drain_queue(queue: :lake_labels)
      assert_received {:jev, %{"state" => state}}
      assert state == %{"title" => "My find", "publisher" => nil, "summary" => nil}
    end

    test "with no Jev key nothing is asked and the item shows no label" do
      Application.delete_env(:regent_jev, :api_key)
      item = collect!("https://harbour.example.com/quiet")
      assert [] = all_enqueued(worker: Label)

      # A question queued before the key went is ended unasked.
      Application.put_env(:regent_jev, :api_key, "test-key")
      later = collect!("https://harbour.example.com/later")
      Application.delete_env(:regent_jev, :api_key)
      assert %{cancelled: 1} = Oban.drain_queue(queue: :lake_labels)

      refute_received {:jev, _asked}

      for source <- [item, later] do
        source = Ash.get!(Source, source.id, actor: %System{})
        assert {source.label, source.label_model, source.labelled_at} == {nil, nil, nil}
      end
    end

    test "past the day's number of questions an item stays unlabelled until the next day" do
      cap(asked_today() + 1)
      first = collect!("https://harbour.example.com/first")
      second = collect!("https://harbour.example.com/second")

      assert %{success: 1, snoozed: 1} = Oban.drain_queue(queue: :lake_labels)

      labels = Map.new([first, second], &{&1.id, Ash.get!(Source, &1.id, actor: %System{}).label})
      assert labels |> Map.values() |> Enum.sort() == [nil, :signal]

      # Waiting, by Oban's own clock, until the day turns.
      tomorrow = DateTime.new!(Date.add(Date.utc_today(), 1), ~T[00:00:00])
      assert [waiting] = all_enqueued(worker: Label)
      assert DateTime.compare(waiting.scheduled_at, tomorrow) != :lt
      assert Map.fetch!(labels, waiting.args["primary_key"]["id"]) == nil
    end
  end

  describe "questions at once" do
    # The race needs separate connections that really commit.
    setup do
      Chainagent.RealCommits.start()
    end

    test "never pass the day's number" do
      cap(asked_today() + 2)

      ids = for n <- 1..5, do: collect!("https://race.example.com/#{n}").id
      jobs = all_enqueued(worker: Label)
      assert length(jobs) == 5

      jobs
      |> Task.async_stream(&Label.perform(%{&1 | attempt: 1}), max_concurrency: 3, timeout: 30_000)
      |> Enum.each(fn {:ok, _result} -> :ok end)

      labelled =
        Source
        |> Ash.Query.filter(id in ^ids and not is_nil(label))
        |> Ash.count!(actor: %System{})

      assert labelled == 2
    end
  end

  defp collect!(url) do
    Research.collect_source!(
      %{
        url: url,
        title: "Port strike ends",
        publisher: "Harbour Post",
        summary: "The strike ended at noon."
      },
      actor: %System{}
    )
  end

  defp asked_today do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
    Source |> Ash.Query.filter(label_asked_at >= ^today) |> Ash.count!(actor: %System{})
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
