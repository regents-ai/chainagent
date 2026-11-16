defmodule Chainagent.Research.Source.AgentRetry do
  @moduledoc """
  A paired agent asks for an unavailable source to be read again, the same on
  every surface: `%{source: source}`, the source as it stands after the ask, its
  `fetch_state` `link_supplied` until the read finishes.

  Every refusal is one `Chainagent.Research.AgentRefused`: no source with that id
  is `source_not_found`, one that is not unavailable `source_not_unavailable`, a
  writer past their `source_retry` allowance `too_many_requests` with
  `retry_after`, and an agent not acting for a person `agent_not_paired` or
  `person_not_here`.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidAttribute
  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Actors.Agent
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRead, AgentRefused, Source}

  @impl true
  def run(input, _opts, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, %Source{} = source} <- Research.get_source(input.arguments.source, actor: actor),
         {:ok, source} <- Research.retry_source(source, actor: actor, load: [:label_state]) do
      {:ok, %{source: AgentRead.source(source)}}
    else
      {:ok, nil} -> refuse("source_not_found")
      {:error, error} -> {:error, refusal(error)}
    end
  end

  def run(_input, _opts, %{actor: %Agent{pairing: :none}}), do: refuse("agent_not_paired")
  def run(_input, _opts, %{actor: %Agent{}}), do: refuse("person_not_here")

  # The pairing ended while the ask ran, or the source or allowance refused it.
  defp refusal(error) do
    case Ash.Error.to_error_class(error) do
      %Ash.Error.Forbidden{} -> AgentRefused.exception(code: "agent_not_paired")
      %Ash.Error.Invalid{errors: errors} -> invalid(errors)
      error -> error
    end
  end

  # A source that is not unavailable has no move back to link supplied; the
  # allowance's refusal carries the seconds left.
  defp invalid(errors) do
    if Enum.any?(errors, &is_struct(&1, NoMatchingTransition)) do
      AgentRefused.exception(code: "source_not_unavailable")
    else
      %InvalidAttribute{vars: vars} = Enum.find(errors, &is_struct(&1, InvalidAttribute))
      AgentRefused.exception(code: "too_many_requests", retry_after: vars[:retry_after])
    end
  end

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
