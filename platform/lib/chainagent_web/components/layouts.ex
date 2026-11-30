defmodule ChainagentWeb.Layouts do
  @moduledoc "Root document layout for the public page and persistent shell."

  use ChainagentWeb, :html

  embed_templates("layouts/*")

  attr :flash, :map, required: true
  attr :inner_content, :any, required: true

  def app(assigns) do
    ~H"""
    {@inner_content}
    <div id="flash-region" aria-live="polite">
      <Regent.Primitives.notice
        :for={tone <- ~w(info error)a}
        :if={message = Phoenix.Flash.get(@flash, tone)}
        tone={Atom.to_string(tone)}
      >
        {message}
      </Regent.Primitives.notice>
    </div>
    """
  end
end
