# Asks the Decision API which side each incoming item of the homepage demo takes, and
# prints the answers that ChainagentWeb.HomeWorkbench saves beside each item (`agent:`).
# The demo's "Agent Takes" button plays those saved answers; the site itself never
# asks. Run it again from the platform folder whenever an incoming item's words change,
# and save what it prints:
#
#     mix run --no-start scripts/home_agent_calls.exs
#
# One paid question per item, through OPENROUTER_API_KEY. Only the demo's own invented
# thesis and items leave the machine.

alias ChainagentWeb.HomeWorkbench

{:ok, _started} = Application.ensure_all_started(:regent_jev)

thesis = "ETH's price rises over the coming weeks, on L2 demand and spot ETF inflows."

questions = %{
  "call" => %{
    instructions:
      "A new item has arrived for a research chain that feeds the thesis. " <>
        "Say which side the item takes on the thesis, or leave it out.",
    choices: %{
      "supports" => "Credible evidence that the thesis holds.",
      "disputes" => "Credible evidence against the thesis.",
      "skip" => "Noise, opinion, or too weak to count either way."
    }
  }
}

model = Keyword.fetch!(Application.fetch_env!(:chainagent, :note_labels), :model)

costs =
  for {chain, items} <- HomeWorkbench.new(Date.utc_today()).queues, item <- items do
    state = %{
      thesis: thesis,
      chain: HomeWorkbench.chain_label(chain),
      item: %{
        source: item.source,
        label: HomeWorkbench.tag_meta(item.tag).label,
        headline: item.text
      }
    }

    case RegentJev.decide(state, questions, model: model) do
      {:ok, %{answers: %{"call" => %{choice: side, confidence: confidence}}} = decision} ->
        IO.puts("#{item.id}  #{side}  #{inspect(confidence)}  #{item.text}")
        decision.cost_usd

      {:error, error} ->
        IO.puts("#{item.id}  no answer: #{inspect(error.reason)}  #{item.text}")
        error.cost_usd || Decimal.new(0)
    end
  end

IO.puts("model #{model}, cost $#{Enum.reduce(costs, Decimal.new(0), &Decimal.add/2)}")
