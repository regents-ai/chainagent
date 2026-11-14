defmodule ChainagentWeb.ExploreLive do
  @moduledoc """
  Explore: every public chain (`Chainagent.Research`), newest first, each as one
  tile with its claim, title, the days its nodes span, its sources, its owner and
  how many attached chains support and dispute its claim. Anyone reads it, as nobody in particular. It is read once for the page, and
  "More" adds the next page under the ones on screen.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Research
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @page 24
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]

  @impl true
  def mount(socket), do: {:ok, assign(socket, chains: %Read{})}

  # The shell renders this with every update of its own; the list is read once.
  @impl true
  def update(%{id: id, account: account}, socket) do
    socket = assign(socket, id: id, signed_in?: account != nil)

    if socket.assigns.chains.generation == 0,
      do: {:ok, read(socket, nil)},
      else: {:ok, socket}
  end

  @impl true
  def handle_event("more", _params, %{assigns: %{chains: %Read{value: {_shown, more}}}} = socket),
    do: {:noreply, read(socket, more)}

  @impl true
  def render(assigns) do
    {shown, more} = assigns.chains.value || {[], nil}
    assigns = assign(assigns, shown: shown, more: more)

    ~H"""
    <article id="explore-page" class="account-page">
      <.page_head title="Explore">
        <:actions :if={@signed_in?}>
          <ChainParts.link_button id="explore-new" navigate={~p"/app/chains"}>New</ChainParts.link_button>
        </:actions>
      </.page_head>

      <Primitives.notice :if={@chains.state in [:error, :stale]} tone="error">
        The chains couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <Primitives.empty_state
        :if={@chains.state == :ready and @shown == []}
        id="explore-empty"
        title="No chains"
      />

      <ul :if={@shown != []} id="explore-chains" class="chain-tiles">
        <li :for={chain <- @shown}>
          <ChainParts.tile id={"explore-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
            <:meta>
              <ChainParts.owner id={"explore-#{chain.id}-owner"} person={chain.owner_person} />
              <ChainParts.standing id={"explore-#{chain.id}"} chain={chain} />
            </:meta>
          </ChainParts.tile>
        </li>
      </ul>

      <div :if={@more} class="chain-more">
        <Primitives.button
          id="explore-more"
          type="button"
          variant="secondary"
          phx-click="more"
          phx-target={@myself}
          phx-disable-with="Loading…"
        >
          More
        </Primitives.button>
      </div>
    </article>
    """
  end

  # The chains on screen and where the next page starts, nil after the last.
  defp read(socket, after_keyset) do
    {shown, _more} = socket.assigns.chains.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :chains, :everyone, fn ->
      with {:ok, page} <- Research.list_public_chains(page: page, load: @tile) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end
end
