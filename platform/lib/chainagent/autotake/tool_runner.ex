defmodule Chainagent.Autotake.ToolRunner do
  @moduledoc "Runs the Board's agent operations with the identity established by MCP."

  alias Chainagent.Actors.Agent
  alias Chainagent.Agents.ToolRefused
  alias Chainagent.Autotake.Operations
  alias ChainagentWeb.{FormErrors, Plugs.AgentWallet}

  @public ~w(takes_list takes_get portfolios_performance buzz_list)a

  def run(%{action: %{name: name}}, %{actor: %Agent{pairing: pairing} = actor})
      when name not in @public and pairing != :active do
    code = AgentWallet.not_person_code(actor)
    {_status, message, hint} = Map.fetch!(AgentWallet.not_person_refusals(), code)
    {:error, ToolRefused.exception(error: %{code: code, message: message, hint: hint})}
  end

  def run(%{action: %{name: name}, arguments: args}, %{actor: actor}) do
    # Ash casts dates and enums to their native types. The shared operation
    # accepts the same wire values from every caller.
    body = Map.new(args, fn {key, value} -> {Atom.to_string(key), wire(value)} end)

    case Operations.run(name, body, actor) do
      {:ok, _status, result} -> {:ok, result}
      {:error, _status, %{error: error}} -> {:error, ToolRefused.exception(error: error)}
    end
  end

  defp wire(%Date{} = value), do: Date.to_iso8601(value)

  defp wire(value) when is_atom(value) and value not in [nil, true, false],
    do: Atom.to_string(value)

  defp wire(value), do: value

  @doc false
  def input_refusal(action, error) do
    code = input_code(action, Enum.map(error.errors, &Map.get(&1, :field)))
    {:error, _status, body} = Operations.refusal(code, %{details: FormErrors.details(error)})
    Jason.encode!(body)
  end

  defp input_code(action, fields) do
    cond do
      :limit in fields -> "invalid_limit"
      action == :portfolios_performance -> "portfolio_not_found"
      :id in fields or action == :takes_get -> "take_not_found"
      action == :takes_add_evidence -> "invalid_evidence"
      action == :strategies_run -> "invalid_strategy"
      action in [:buzz_list, :buzz_post] -> "invalid_buzz"
      true -> "invalid_take"
    end
  end
end
