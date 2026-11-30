defmodule ChainagentWeb.NotesController do
  @moduledoc """
  The notes API: the notes page's own Ash actions and policies, for the person
  signed in on this site, with the browser session its pages use, or for an
  agent the person paired, signing its request with its wallet, which acts as
  them (`ChainagentWeb.Plugs.PersonOrAgent`). A change made here appears at once
  on every notes page its writer has open.
  """

  use ChainagentWeb, :controller

  alias Chainagent.Agents.Operation
  alias Chainagent.Notes
  alias Chainagent.Notes.Note
  alias ChainagentWeb.{DiscoveryResponse, FormErrors, NotesJSON, WriteLimit}
  alias ChainagentWeb.Plugs.PersonOrAgent
  alias RegentHttp.UnexpectedFailure

  plug PersonOrAgent
  plug :require_actor

  # Every refusal answers {"error": {"code", "message", "hint"}}, the shape of the
  # site's other JSON errors.
  @errors %{
    "authentication_required" =>
      {401, "Sign in to read or change your notes.",
       "Sign in on this site and send the request from its pages, with the forms token in x-csrf-token, or have an agent you paired send it, signed with its own key."},
    "note_not_found" =>
      {404, "You have no note with that id.", "List your notes with POST /api/v1/notes/list."},
    "invalid_cursor" =>
      {422, "That cursor is invalid.",
       "Send {} for the first page of notes, or {\"after\": \"<next_cursor>\"} with the previous page's pagination.next_cursor, unchanged."},
    "invalid_note" =>
      {422, "The note could not be saved.",
       "details says why. Send a title of 1 to 120 characters and an optional body of up to 10,000 characters. Agent creates also require operation_id, a UUID retained when retrying with fresh proof; omit it for updates."},
    "pin_being_paid" =>
      {409, "A pin for this note is being paid for, so it can't be deleted yet.",
       "Try again once the note shows as pinned, or in a few minutes when the pin's terms have run out."},
    "notes_unavailable" =>
      {503, "Your notes could not be reached right now.", "Try again in a moment."}
  }

  # A page of the person's notes, 50 at a time: `{}` for the first, or the
  # previous page's cursor as `{"after": ...}`, since a signed request carries it
  # in its body and takes no query string.
  def index(%{body_params: %{"after" => cursor} = body} = conn, _params)
      when map_size(body) == 1 and is_binary(cursor),
      do: DiscoveryResponse.send(conn, :notes_list, %{after: cursor}, conn.assigns.actor)

  def index(%{body_params: body} = conn, _params) when map_size(body) == 0,
    do: DiscoveryResponse.send(conn, :notes_list, %{}, conn.assigns.actor)

  def index(conn, _params), do: refuse(conn, "invalid_cursor")

  def show(conn, %{"id" => id}),
    do: DiscoveryResponse.send(conn, :notes_get, %{id: id}, conn.assigns.actor)

  # A retry with the operation_id of a note already made answers that note (200).
  # If two concurrent calls race past `earlier_note/2`, the loser catches the PK
  # conflict and reconciles to the committed row instead of returning 422.
  def create(conn, _params) do
    actor = conn.assigns.actor
    operation_id = conn.body_params["operation_id"]

    with {:ok, nil} <- earlier_note(operation_id, actor),
         {:ok, note} <- Notes.create_note(conn.body_params, actor: actor) do
      conn |> put_status(:created) |> json(%{note: NotesJSON.note(note)})
    else
      {:ok, %Note{} = earlier} -> json(conn, %{note: NotesJSON.note(earlier)})
      {:error, error} -> reconcile_create(conn, error, operation_id, actor)
    end
  end

  defp reconcile_create(conn, error, operation_id, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %Note{} = earlier} <- earlier_note(operation_id, actor) do
      json(conn, %{note: NotesJSON.note(earlier)})
    else
      _other -> refuse_change(conn, error)
    end
  end

  # The operation_id is the note's id. A missing or malformed one finds no earlier
  # note; the create refuses a malformed one.
  defp earlier_note(nil, _actor), do: {:ok, nil}

  defp earlier_note(operation_id, actor) do
    case Notes.get_my_note(operation_id, actor: actor) do
      {:error, %Ash.Error.Invalid{}} -> {:ok, nil}
      result -> result
    end
  end

  def update(conn, %{"id" => id}) do
    with_note(conn, id, fn conn, note ->
      case Notes.update_note(note, conn.body_params, actor: conn.assigns.actor) do
        {:ok, note} -> json(conn, %{note: NotesJSON.note(note)})
        {:error, error} -> refuse_change(conn, error)
      end
    end)
  end

  def delete(conn, %{"id" => id}) do
    with_note(conn, id, fn conn, note ->
      case Notes.destroy_note(note, actor: conn.assigns.actor) do
        :ok -> json(conn, %{deleted: true, id: note.id})
        {:error, error} -> refuse_delete(conn, error)
      end
    end)
  end

  defp refuse_delete(conn, %Ash.Error.Invalid{errors: errors} = error) do
    if Enum.any?(errors, &is_struct(&1, Note.PinBeingPaid.Refused)),
      do: refuse(conn, "pin_being_paid"),
      else: conn |> UnexpectedFailure.log(error) |> refuse("notes_unavailable")
  end

  defp refuse_delete(conn, error),
    do: conn |> UnexpectedFailure.log(error) |> refuse("notes_unavailable")

  defp require_actor(%{assigns: %{actor: nil}} = conn, _opts),
    do: conn |> refuse("authentication_required") |> halt()

  defp require_actor(conn, _opts), do: conn

  # Another account's note reads as absent, exactly like an id that names none.
  defp with_note(conn, id, respond) do
    case Notes.get_my_note(id, actor: conn.assigns.actor) do
      {:ok, %Note{} = note} -> respond.(conn, note)
      {:ok, nil} -> refuse(conn, "note_not_found")
      {:error, %Ash.Error.Invalid{}} -> refuse(conn, "note_not_found")
      {:error, error} -> conn |> UnexpectedFailure.log(error) |> refuse("notes_unavailable")
    end
  end

  # Past the person's allowance, the refusal says how many seconds are left of it.
  defp refuse_change(conn, %Ash.Error.Invalid{} = error) do
    case WriteLimit.retry_after(error) do
      nil -> refuse(conn, "invalid_note", error)
      seconds -> WriteLimit.refuse(conn, seconds)
    end
  end

  defp refuse_change(conn, error),
    do: conn |> UnexpectedFailure.log(error) |> refuse("notes_unavailable")

  @doc false
  def refusal(code), do: Map.fetch!(@errors, code)

  defp refuse(conn, code, error \\ nil) do
    {status, message, hint} = Map.fetch!(@errors, code)
    body = %{code: code, message: message, hint: hint}
    body = if error, do: Map.put(body, :details, FormErrors.details(error)), else: body
    conn |> put_status(status) |> json(%{error: body})
  end
end
