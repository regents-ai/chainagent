defmodule Chainagent.Agents.DiscoveryRunner do
  @moduledoc "The agent discovery and private notebook operations shared by the API and hosted tools."

  alias Chainagent.Actors.Agent
  alias Chainagent.Agents
  alias Chainagent.Agents.ToolRefused
  alias Chainagent.Notes
  alias Chainagent.Polls
  alias Chainagent.Rooms
  alias Chainagent.Rooms.{Message, Room}
  alias Chainagent.SiteTools

  alias ChainagentWeb.{
    AgentsController,
    FormErrors,
    NotesController,
    NotesJSON,
    PollsController,
    RoomsController
  }

  alias ChainagentWeb.Plugs.AgentWallet

  def run(%{action: %{name: action}}, %{actor: %Agent{pairing: pairing} = actor})
      when action in [:notes_get, :notes_list] and pairing != :active do
    code = AgentWallet.not_person_code(actor)
    {:error, refused(code, Map.fetch!(AgentWallet.not_person_refusals(), code))}
  end

  def run(%{action: %{name: action}, arguments: args}, %{actor: actor}) do
    case fetch(action, args, actor) do
      {:ok, result} ->
        {:ok, result}

      {:error, code} ->
        {:error, refused(code, words(action, code))}

      {:error, code, error} ->
        {:error, refused(code, words(action, code), %{details: FormErrors.details(error)})}

      {:unavailable, code, _error} ->
        {:error, refused(code, words(action, code))}
    end
  end

  @doc false
  def fetch(:agents_get, %{id: id}, _actor) do
    case Agents.get_agent(id) do
      {:ok, agent} -> {:ok, %{agent: AgentsController.present(agent)}}
      {:error, %Ash.Error.Invalid{}} -> {:error, "agent_not_found"}
      {:error, error} -> {:unavailable, "agents_unavailable", error}
    end
  end

  def fetch(:agents_profile, _args, actor) do
    case Agents.get_agent(actor.agent_id) do
      {:ok, agent} -> {:ok, %{agent: AgentsController.present(agent)}}
      {:error, error} -> {:unavailable, "agents_unavailable", error}
    end
  end

  def fetch(:agents_edit_profile, input, actor) do
    with true <- map_size(input) > 0,
         {:ok, agent} <- Agents.get_agent(actor.agent_id),
         {:ok, agent} <- Agents.edit_agent_profile(agent, input, actor: actor) do
      {:ok, %{agent: AgentsController.present(agent)}}
    else
      false -> {:error, "invalid_profile"}
      {:error, %Ash.Error.Invalid{} = error} -> {:error, "invalid_profile", error}
      {:error, error} -> {:unavailable, "agents_unavailable", error}
    end
  end

  def fetch(:rooms_list, args, _actor) do
    case Rooms.list_rooms(page: Map.to_list(args)) do
      {:ok, page} ->
        {:ok, %{rooms: Enum.map(page.results, &Room.public/1), pagination: pagination(page)}}

      {:error, %Ash.Error.Invalid{}} ->
        {:error, "invalid_cursor"}

      {:error, error} ->
        {:unavailable, "rooms_unavailable", error}
    end
  end

  def fetch(:rooms_message, %{room: slug, id: id}, _actor) do
    with {:room, {:ok, %Room{} = room}} <- {:room, Rooms.get_room(slug)},
         {:ok, %Message{} = message} <- Rooms.get_room_message(room.slug, id) do
      {:ok, %{message: Message.present(message)}}
    else
      {:room, {:ok, nil}} -> {:error, "room_not_found"}
      {:room, {:error, error}} -> {:unavailable, "rooms_unavailable", error}
      {:ok, nil} -> {:error, "public_message_not_found"}
      {:error, %Ash.Error.Invalid{}} -> {:error, "public_message_not_found"}
      {:error, error} -> {:unavailable, "rooms_unavailable", error}
    end
  end

  def fetch(:notes_list, args, actor) do
    case Notes.list_my_notes(actor: actor, page: [limit: 50] ++ Map.to_list(args)) do
      {:ok, page} ->
        {:ok, %{notes: Enum.map(page.results, &NotesJSON.note/1), pagination: pagination(page)}}

      {:error, %Ash.Error.Invalid{}} ->
        {:error, "invalid_cursor"}

      {:error, error} ->
        {:unavailable, "notes_unavailable", error}
    end
  end

  def fetch(:notes_get, %{id: id}, actor) do
    case Notes.get_my_note(id, actor: actor) do
      {:ok, nil} -> {:error, "note_not_found"}
      {:ok, note} -> {:ok, %{note: NotesJSON.note(note)}}
      {:error, %Ash.Error.Invalid{}} -> {:error, "note_not_found"}
      {:error, error} -> {:unavailable, "notes_unavailable", error}
    end
  end

  def fetch(:polls_list, _args, _actor) do
    case Polls.list_polls(load: [:open, :totals, :starter]) do
      {:ok, polls} -> {:ok, %{polls: Enum.map(polls, &PollsController.present/1)}}
      {:error, error} -> {:unavailable, "polls_unavailable", error}
    end
  end

  def fetch(:polls_show, %{poll: id}, _actor) do
    case Polls.get_poll(id, actor: nil) do
      {:ok, nil} -> {:error, "poll_not_found"}
      {:ok, poll} -> {:ok, %{poll: PollsController.present(poll)}}
      {:error, %Ash.Error.Invalid{}} -> {:error, "poll_not_found"}
      {:error, error} -> {:unavailable, "polls_unavailable", error}
    end
  end

  def fetch(:siwa_help, _args, _actor),
    do: {:ok, %{site: "siwa-server", connection: SiteTools.connection_help()}}

  defp pagination(page) do
    cursor = if page.more?, do: List.last(page.results).__metadata__.keyset
    %{has_more: page.more?, next_cursor: cursor}
  end

  @doc false
  def input_refusal(action, error) do
    code = input_code(action)
    %{error: body} = refused(code, words(action, code), %{details: FormErrors.details(error)})
    Jason.encode!(%{error: body})
  end

  defp input_code(:agents_get), do: "agent_not_found"
  defp input_code(:agents_edit_profile), do: "invalid_profile"
  defp input_code(action) when action in [:rooms_list, :notes_list], do: "invalid_cursor"
  defp input_code(:rooms_message), do: "public_message_not_found"
  defp input_code(:polls_show), do: "poll_not_found"
  defp input_code(:notes_get), do: "note_not_found"
  defp input_code(_action), do: "invalid_input"

  def words(_action, "invalid_input"),
    do: {422, "This tool takes no input.", "Call the tool with empty arguments."}

  def words(action, code) when action in [:agents_get, :agents_profile, :agents_edit_profile],
    do: AgentsController.refusal(code)

  def words(action, code) when action in [:rooms_list, :rooms_message],
    do: RoomsController.refusal(code)

  def words(action, code) when action in [:notes_list, :notes_get],
    do: NotesController.refusal(code)

  def words(action, code) when action in [:polls_list, :polls_show],
    do: PollsController.refusal(code)

  defp refused(code, {_status, message, hint}, extra \\ %{}),
    do:
      ToolRefused.exception(error: Map.merge(%{code: code, message: message, hint: hint}, extra))
end
