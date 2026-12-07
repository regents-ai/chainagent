defmodule ChainagentWeb.ChainBearingsPageTest do
  # Invariant: a public chain's page lists the items placed on it that support
  # its claim under For and those that contradict it under Against, newest kept
  # first, five at a time with More, each with its publisher and the day kept;
  # an item that bears neither way is in neither list. It is a list, never a
  # count or a score.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {person, account} = person()
    %{person: person, agent: paired_agent(account), chain: chain!(person)}
  end

  test "For and Against, newest first, five at a time with More", ctx do
    bearings = List.duplicate(:supports, 6) ++ [:contradicts, :neither]

    titles =
      for {bearing, at} <- Enum.with_index(bearings) do
        title = "Report #{at} #{bearing}"
        place!(ctx, title, bearing, at)
        title
      end

    {:ok, _public} = publish(ctx.chain.id, ctx.person)
    {:ok, view, _html} = live(visitor(), "/chains/#{ctx.chain.id}")

    supporting = titles |> Enum.take(6) |> Enum.reverse()
    assert shown(view, "#chain-for") == Enum.take(supporting, 5)
    assert shown(view, "#chain-against") == ["Report 6 contradicts"]
    assert has_element?(view, "#chain-for", "Harbour Post")
    refute has_element?(view, "#chain-bearings", "Report 7 neither")
    refute has_element?(view, "#chain-against-more")

    view |> element("#chain-for-more") |> render_click()
    assert shown(view, "#chain-for") == supporting
    refute has_element?(view, "#chain-for-more")
  end

  test "an empty list says so in plain words", ctx do
    {:ok, _public} = publish(ctx.chain.id, ctx.person)
    {:ok, view, _html} = live(visitor(), "/chains/#{ctx.chain.id}")

    assert has_element?(view, "#chain-for-empty", "Nothing placed on this C&E Chain supports")
    assert has_element?(
             view,
             "#chain-against-empty",
             "Nothing placed on this C&E Chain contradicts"
           )
  end

  defp place!(ctx, title, bearing, revision) do
    item =
      Research.collect_source!(
        %{
          url: "https://harbour.example.com/" <> Ecto.UUID.generate(),
          title: title,
          publisher: "Harbour Post"
        },
        actor: %System{}
      )

    Research.agent_keep_and_place!(
      %{
        source: item.id,
        chain: ctx.chain.id,
        bearing: bearing,
        reason: "Bears on the claim",
        expected_revision: revision,
        operation_id: Ecto.UUID.generate()
      },
      actor: ctx.agent
    )
  end

  defp shown(view, list) do
    view
    |> element(list)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(".chain-bearing__title")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
