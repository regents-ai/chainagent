defmodule ChainagentWeb.TimeZoneTest do
  # Invariant: slices keep their UTC boundaries and are named in the reader's zone.
  # - a day or hour is named by its local start and end, the zone named once, or
  #   at both ends when the clocks change inside it;
  # - a zone whose midnight is UTC's names the slice by its days;
  # - the page's first render, and a zone the zone database does not know, are UTC;
  #   once connected with a known zone, the Feed and the Lake name it.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Repo
  alias Chainagent.Research.Slice
  alias ChainagentWeb.TimeZone

  @endpoint ChainagentWeb.Endpoint
  @new_york "America/New_York"

  describe "slice_name/2" do
    test "a UTC day in New York runs from the evening before to the evening of" do
      day = Slice.at(:day, ~U[2026-11-15 12:00:00Z])

      assert TimeZone.slice_name(day, @new_york) == "14 Nov 2026, 19:00 – 15 Nov, 19:00 EST"
      assert TimeZone.slice_name(day, "Etc/UTC") == "15 Nov 2026 UTC"
    end

    test "an hour is its day and its two local clock times" do
      hour = Slice.at(:hour, ~U[2026-11-15 02:30:00Z])
      assert TimeZone.slice_name(hour, @new_york) == "14 Nov 2026, 21:00–22:00 EST"
    end

    test "a slice the clocks change inside names the zone at both ends" do
      # New York leaves summer time at 06:00 UTC on 1 Nov 2026.
      day = Slice.at(:day, ~U[2026-11-01 12:00:00Z])
      assert TimeZone.slice_name(day, @new_york) == "31 Oct 2026, 20:00 EDT – 1 Nov, 19:00 EST"
    end

    test "a week in a zone on UTC's midnight is named by its first and last days" do
      week = Slice.at(:week, ~U[2026-11-15 12:00:00Z])
      assert TimeZone.slice_name(week, "Europe/London") == "9 Nov 2026 – 15 Nov 2026 GMT"
    end
  end

  describe "the pages" do
    setup do
      owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
      on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
      :ok
    end

    test "the first render is UTC, and the connected page names the reader's zone" do
      local = DateTime.shift_zone!(DateTime.utc_now(), @new_york).zone_abbr

      for {path, name} <- [{"/feed", "#feed-slice-name"}, {"/lake", "#lake-slice-name"}] do
        first = visitor() |> get(path) |> html_response(200)
        assert first |> LazyHTML.from_document() |> LazyHTML.query(name) |> LazyHTML.text() =~ "UTC"

        {:ok, view, _html} = visitor() |> put_connect_params(%{"time_zone" => @new_york}) |> live(path)
        shown = view |> element(name) |> render()
        assert shown =~ local, path
        refute shown =~ "UTC", path
      end
    end

    test "a zone the zone database does not know shows UTC" do
      for zone <- ["Mars/Olympus_Mons", "", "../etc/passwd"] do
        {:ok, view, _html} = visitor() |> put_connect_params(%{"time_zone" => zone}) |> live("/feed")
        assert view |> element("#feed-slice-name") |> render() =~ "UTC", zone
      end
    end
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
