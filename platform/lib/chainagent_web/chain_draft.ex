defmodule ChainagentWeb.ChainDraft do
  @moduledoc "The visitor’s in-memory chain outline. Only included notes travel to the editor."

  @modes ~w(reporting thesis prediction)
  @kinds ~w(Fact Signal Prior)
  @templates [
    {"eth", "ETH L2 & ETF Catalyst"},
    {"rates", "Rate Cut Liquidity"},
    {"blank", "Blank Thesis"}
  ]
  defstruct [:title, :claim, :mode, :template, :operation_id, nodes: []]

  def templates, do: @templates
  def modes, do: @modes
  def kinds, do: @kinds
  def full?(draft), do: Enum.count_until(draft.nodes, 20) == 20

  def start("eth") do
    build(
      "eth",
      "ETH L2 & ETF Catalyst",
      "ETF inflows could amplify demand for Ethereum settlement.",
      "thesis",
      [
        {"Fact", "Compare daily spot ETF net flows"},
        {"Signal", "Track rollup settlement fees"},
        {"Prior", "Check earlier inflow cycles"}
      ]
    )
  end

  def start("rates") do
    build(
      "rates",
      "Rate Cut Liquidity",
      "A rate cut could ease funding before credit demand picks up.",
      "prediction",
      [
        {"Fact", "Check the policy rate decision"},
        {"Signal", "Compare overnight funding spreads"}
      ]
    )
  end

  def start("blank"), do: build("blank", "", "", "thesis", [])

  defp build(template, title, claim, mode, notes) do
    nodes = for {{kind, text}, id} <- Enum.with_index(notes, 1), do: node(id, kind, text)

    %__MODULE__{
      template: template,
      title: title,
      claim: claim,
      mode: mode,
      nodes: nodes,
      operation_id: Ecto.UUID.generate()
    }
  end

  def edit(draft, %{"title" => title, "claim" => claim, "mode" => mode})
      when is_binary(title) and is_binary(claim) and mode in @modes do
    revise(draft, %{
      draft
      | title: String.slice(title, 0, 200),
        claim: String.slice(claim, 0, 300),
        mode: mode
    })
  end

  def edit(draft, _fields), do: draft

  def add(draft, %{"kind" => kind, "text" => text}) when kind in @kinds and is_binary(text) do
    text = text |> String.trim() |> String.slice(0, 180)

    if text == "" or full?(draft) do
      draft
    else
      next = node(length(draft.nodes) + 1, kind, text)
      revise(draft, %{draft | nodes: draft.nodes ++ [next]})
    end
  end

  def add(draft, _fields), do: draft

  def toggle(draft, id) do
    nodes =
      Enum.map(draft.nodes, fn item ->
        if Integer.to_string(item.id) == id, do: %{item | included: !item.included}, else: item
      end)

    revise(draft, %{draft | nodes: nodes})
  end

  defp node(id, kind, text), do: %{id: id, kind: kind, text: text, included: true}
  defp revise(draft, draft), do: draft
  defp revise(_previous, draft), do: %{draft | operation_id: Ecto.UUID.generate()}

  def fields(draft) do
    notes =
      draft.nodes |> Enum.filter(& &1.included) |> Enum.map_join("\n", &"#{&1.kind} · #{&1.text}")

    %{
      "title" => draft.title,
      "claim" => draft.claim,
      "mode" => draft.mode,
      "description" => notes
    }
  end

  def cli(fields, operation_id) do
    payload = fields |> Map.put("operation_id", operation_id) |> Jason.encode!()
    # Compact JSON occupies one line, and the quoted delimiter keeps every character literal.
    "regents chainagent chains create <<'CHAIN'\n#{payload}\nCHAIN"
  end
end
