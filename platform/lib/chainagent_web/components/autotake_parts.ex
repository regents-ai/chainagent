defmodule ChainagentWeb.Components.AutotakeParts do
  @moduledoc "Presentation and session-bound controls shared by the three paper-research pages."

  use Phoenix.Component

  alias Chainagent.Actors.Human
  alias ChainagentWeb.Format
  alias ChainagentWeb.Live.Session

  def init(socket) do
    socket
    |> Session.check_component_lease(&with_account/2)
    |> assign(actor: nil, notice: nil, operation_id: Ecto.UUID.generate())
  end

  def with_account(socket, account) do
    actor = account && Human.for_account(account)

    if actor == socket.assigns.actor,
      do: socket,
      else: assign(socket, actor: actor, notice: nil, operation_id: Ecto.UUID.generate())
  end

  def refusal(socket, %{error: error}) do
    messages =
      for %{field: field, message: message} <- Map.get(error, :details, []),
          do: "#{field} · #{message}"

    advice = [error.message, Map.get(error, :detail), Map.get(error, :hint)]
    assign(socket, :notice, Enum.join(Enum.reject(advice ++ messages, &is_nil/1), " "))
  end

  @doc "A plain-text record field occupying one Markdown line."
  def markdown(value) do
    value
    |> to_string()
    |> String.replace(~r/\s+/u, " ")
    |> String.replace(~r/([\\\[\]*_<>!`#|])/u, "\\\\\\1")
  end

  def label(value), do: value |> String.replace("_", " ") |> String.capitalize()

  attr :text, :string, required: true

  def post_content(assigns) do
    # Captured handles occupy the odd positions; every segment is escaped by HEEx.
    segments =
      Regex.split(
        ~r/(?<![A-Za-z0-9._%+-])(@[A-Za-z0-9_-](?:[A-Za-z0-9_.-]{0,38}[A-Za-z0-9_-])?)/u,
        assigns.text,
        include_captures: true
      )

    assigns = assign(assigns, :segments, Enum.with_index(segments))

    ~H"""
    <p class="board-post__content">
      <span :for={{segment, index} <- @segments} class={rem(index, 2) == 1 && "board-mention"}>{segment}</span>
    </p>
    """
  end

  def sign_in(assigns) do
    ~H"""
    <Regent.Primitives.button type="button" data-account-target="sign-in">Sign in</Regent.Primitives.button>
    """
  end

  attr :take, :any, required: true

  def kpis(assigns) do
    assigns = assign(assigns, :portfolio, List.first(assigns.take.portfolios))

    ~H"""
    <dl class="board-kpis">
      <div :if={@portfolio}>
        <dt>{if @portfolio.mode == :sandbox, do: "Sandbox return", else: "Paper return"}</dt><dd>
          {Format.percent(@portfolio.total_return_pct, signed: true)}
        </dd>
      </div>
      <div :if={@portfolio}>
        <dt>Max drawdown</dt><dd>{Format.percent(@portfolio.max_drawdown_pct)}</dd>
      </div>
      <div :if={!@portfolio}>
        <dt>Portfolio</dt><dd>Forecast only</dd>
      </div>
      <div :if={@take.forecast_confidence}>
        <dt>Confidence</dt><dd>{@take.forecast_confidence}%</dd>
      </div>
      <div :if={@take.forecast_outcome in [:confirmed, :falsified]}>
        <dt>Outcome</dt><dd>{String.capitalize(to_string(@take.forecast_outcome))}</dd>
      </div>
      <div :if={
        @take.forecast_outcome == :pending && @take.forecast_date &&
          Date.before?(@take.forecast_date, Date.utc_today())
      }>
        <dt>Status</dt><dd>Past target date</dd>
      </div>
    </dl>
    """
  end
end
