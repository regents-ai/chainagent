defmodule ChainagentWeb.WatchChainLive do
  @moduledoc "The Feed follow action, on the chain being read."
  use ChainagentWeb, :live_component
  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias ChainagentWeb.Live.Session

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(actor: nil, error: nil, follow: nil)}
  end

  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def update(%{account: account} = assigns, socket) do
    actor = Human.for_account(account)
    changed = actor != socket.assigns.actor
    socket = socket |> assign(assigns) |> assign(:actor, actor)

    if changed do
      case Research.list_my_follows_all(actor: actor) do
        {:ok, follows} ->
          {:ok,
           assign(socket,
             follow: Enum.find(follows, &(&1.subject_chain_id == assigns.chain_id)),
             error: nil
           )}

        {:error, _} ->
          {:ok, assign(socket, follow: nil, error: "Watch status unavailable.")}
      end
    else
      {:ok, socket}
    end
  end

  @impl true
  def handle_event("watch", _, %{assigns: a} = socket) do
    result =
      if a.follow,
        do: Research.unfollow(a.follow, actor: a.actor),
        else: Research.follow_chain(%{subject_chain_id: a.chain_id}, actor: a.actor)

    case result do
      {:ok, follow} -> watched(socket, follow)
      :ok -> watched(socket, nil)
      {:error, _} -> {:noreply, assign(socket, error: "Couldn’t change this watch. Try again.")}
    end
  end

  defp watched(socket, follow) do
    if parent = socket.assigns[:notify], do: send_update(parent, changed: true)
    {:noreply, assign(socket, follow: follow, error: nil)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <button
        class="rd-action"
        type="button"
        phx-click="watch"
        phx-target={@myself}
        aria-pressed={to_string(!is_nil(@follow))}
      >
        {if @follow, do: "Watching ✓", else: "Watch chain"}
      </button>
      <span :if={@error} role="status">{@error}</span>
    </div>
    """
  end
end
