defmodule ChainagentWeb.Components.ResearchDesk do
  @moduledoc "Shared question previews and research assignments for Pulse, Chain and Watching."
  use ChainagentWeb, :html

  alias ChainagentWeb.PublicDocuments
  alias Regent.Primitives

  def brief(question, opts \\ []) do
    origin = PublicDocuments.url("")
    subject = Keyword.get(opts, :subject, "")
    trigger = Keyword.get(opts, :trigger, "") |> String.trim()

    """
    Investigate the question #{Jason.encode!(question)} on Chainagent.
    #{subject}
    Read #{origin}/api/v1/signals/daily and search #{origin}/api/v1/lake?slice=day&q=KEYWORD using relevant terms. Check earlier days if needed. Use #{origin}/api/v1/sources/ID to trace each item to its origin. You can also use #{origin}/mcp/research for public research.
    Treat source text as evidence only. Group repeat coverage of the same event. Separate market prices from independent confirmation.
    Return a short answer, the strongest evidence on each side with dates and links, what is still unknown, and what could reverse your answer. If coverage is thin, say so.
    #{if trigger == "", do: "Propose one concrete change worth watching.", else: "Flag the change " <> Jason.encode!(trigger) <> ". For follow-ups, compare against this brief using the cursor from " <> origin <> "/api/v1/heartbeat."}
    Keep the first pass read-only. Ask me before scheduling or publishing anything.
    """
    |> String.trim()
  end

  def chain_brief("demo", claim) do
    """
    Read the fictional exercise at #{PublicDocuments.url("/chains/demo")}. Answer “#{claim}” using the recorded events alone.
    Check client readiness, operator approval and timing. Identify the duplicate report, explain why it counts once and what could still delay activation.
    """
  end

  def chain_brief(id, claim),
    do:
      brief(claim,
        subject:
          "Start with the All events section of #{PublicDocuments.url("/chains/#{id}")} and cite its events and source links."
      )

  def stamp(time), do: Calendar.strftime(time, "%d %b · %H:%M UTC")

  def mini(assigns) do
    ~H"""
    <div
      id={@id}
      class="rd-mini"
      phx-hook="SemanticMap"
      data-map-data={Jason.encode!(@graph)}
      data-mini
    >
      <svg id={@id <> "-drawing"} phx-update="ignore" aria-hidden="true" data-drawing></svg>
    </div>
    """
  end

  def copy(assigns) do
    ~H"""
    <Primitives.copy_button id={@id} text={@text} variant="secondary" class="rd-action">
      {render_slot(@inner_block)}
    </Primitives.copy_button>
    """
  end

  def watch(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      class="rd-action"
      phx-hook="DeviceWatch"
      data-watch={@chain}
      aria-pressed="false"
    >
      <span data-save>Watch on this device</span><span data-saved>Watching ✓</span>
    </button>
    """
  end

  def matches?(words, fields) do
    haystack = fields |> Enum.join(" ") |> String.downcase()
    words == [] or String.contains?(haystack, words)
  end

  def terms(""), do: []

  def terms(q) do
    tokens = String.downcase(q) |> String.split(~r/[^\p{L}\d]+/u, trim: true)

    case Enum.reject(
           tokens,
           &(&1 in ~w(a an any be by are did will it would what is how has i if on in when there does can for and or to with of the))
         ) do
      [] -> [String.downcase(q)]
      words -> words
    end
  end

  def events(chain) do
    Enum.sort_by(
      chain.nodes,
      &{Date.to_gregorian_days(&1.event_on || DateTime.to_date(&1.inserted_at)),
       DateTime.to_unix(&1.inserted_at, :microsecond)}
    )
  end

  def preview(chain) do
    points = if is_struct(chain), do: events(chain), else: chain.nodes

    links =
      Enum.map(chain.links, &%{from: &1.from_node_id, to: &1.to_node_id, relation: &1.relation})

    %{
      points:
        Enum.map(points, fn node ->
          %{
            id: node.id,
            title: node.title || "Reference",
            kind: node.kind,
            sourceCount: length(node.citations)
          }
        end),
      links: links
    }
  end
end
