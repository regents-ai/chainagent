defmodule ChainagentWeb.Components.PageHead do
  @moduledoc """
  The title row every page inside the shell opens with: the page's name, an
  optional tip that explains it, the page's own actions on the right, and an
  optional short visible subtitle when the route's role needs to be clear at a glance.
  """

  use Phoenix.Component

  attr :title, :string, required: true, doc: "the page's name in plain words"
  attr :id, :string, default: "page-title"

  slot :heading,
    doc: "the name as the title shows it, when that is more than words, such as an address"

  slot :subtitle, doc: "one short visible line clarifying what the page is for"
  slot :tip, doc: "one or two sentences on what the page is for"
  slot :actions, doc: "the page's own buttons or links"

  def page_head(assigns) do
    ~H"""
    <header class="page-head">
      <h1 id={@id} tabindex="-1">{if @heading != [], do: render_slot(@heading), else: @title}</h1>
      <Regent.Primitives.tip :if={@tip != []} id={"#{@id}-tip"} label={"About #{@title}"}>
        {render_slot(@tip)}
      </Regent.Primitives.tip>
      <div :if={@actions != []} class="page-head__actions">{render_slot(@actions)}</div>
      <p :if={@subtitle != []} class="page-head__subtitle"><span>{render_slot(@subtitle)}</span></p>
    </header>
    """
  end

  attr :id, :string, required: true
  slot :inner_block, required: true, doc: "one short line, such as \"Sign in to keep notes.\""

  @doc "What a signed-out visitor sees in place of a page that needs an account."
  def signed_out(assigns) do
    ~H"""
    <section id={@id} class="page-signed-out">
      <p>{render_slot(@inner_block)}</p>
      <Regent.Primitives.button type="button" data-account-target="sign-in">
        Sign in
      </Regent.Primitives.button>
    </section>
    """
  end
end
