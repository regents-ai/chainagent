defmodule Chainagent.Research.Source.AgentBring do
  @moduledoc """
  A paired agent brings a link to the public Lake, as its person can on the Lake
  page (`Chainagent.Research.Source.Bring`), the same on every surface:
  `%{outcome, source}`, `accepted` when this call brought it and `duplicate`
  when it was already brought, the source as it stands. Bringing the same link
  again changes nothing, so a retry is safe without a key.

  Every refusal is one `Chainagent.Research.AgentRefused`: a link the site does
  not take is `invalid_url`, a writer past their `source` allowance
  `too_many_requests` with `retry_after`, other input the change cannot take
  `invalid_change`, and an agent not acting for a person `agent_not_paired` or
  `person_not_here`.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidAttribute
  alias Chainagent.Actors.Agent
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRead, AgentRefused}

  @impl true
  def run(input, _opts, %{actor: %Agent{pairing: :active} = actor}) do
    case Research.bring_link(input.arguments, actor: actor) do
      {:ok, source} ->
        outcome = if source.__metadata__.brought, do: "accepted", else: "duplicate"
        {:ok, %{outcome: outcome, source: AgentRead.source(source)}}

      {:error, error} ->
        {:error, refusal(error)}
    end
  end

  def run(_input, _opts, %{actor: %Agent{pairing: :none}}), do: refuse("agent_not_paired")
  def run(_input, _opts, %{actor: %Agent{}}), do: refuse("person_not_here")

  defp refusal(error) do
    case Ash.Error.to_error_class(error) do
      %Ash.Error.Forbidden{} -> AgentRefused.exception(code: "agent_not_paired")
      %Ash.Error.Invalid{errors: errors} = invalid -> invalid(errors, invalid)
      error -> error
    end
  end

  defp invalid(errors, invalid) do
    case Enum.find(errors, &is_struct(&1, InvalidAttribute)) do
      %InvalidAttribute{vars: vars, field: field} ->
        cond do
          seconds = vars[:retry_after] ->
            AgentRefused.exception(code: "too_many_requests", retry_after: seconds)

          field == :url ->
            AgentRefused.exception(code: "invalid_url")

          true ->
            AgentRefused.exception(code: "invalid_change", cause: invalid)
        end

      nil ->
        AgentRefused.exception(code: "invalid_change", cause: invalid)
    end
  end

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
