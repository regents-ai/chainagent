defmodule ChainagentWeb.Components.AgentMessage do
  @moduledoc """
  The Agent Message dialog offers an agent prompt, a hosted MCP call and a signed HTTP request
  for leaving a private message under the site's `topic`. The MCP tool and HTTP route come
  from `priv/tool_manifest.json`.

  Below the texts, a signed-in person leaves a message themselves
  (`ChainagentWeb.Components.AgentMessage.Form`); a signed-out visitor sees only
  the texts.
  """

  use Phoenix.Component

  alias ChainagentWeb.PublicDocuments

  manifest = Application.app_dir(:chainagent, "priv/tool_manifest.json")
  @external_resource manifest

  %{"name" => tool, "route" => "POST " <> path} =
    manifest
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("tools")
    |> Enum.find(&(&1["operation_id"] == "leaveMessage"))

  @tool tool
  @path path

  @doc """
  The three paste-ready texts for leaving a message under `topic`, each with its
  title for the agent prompt, hosted MCP call or signed HTTP request.
  """
  @spec texts(String.t()) :: [%{id: String.t(), title: String.t(), text: String.t()}]
  def texts(topic) do
    site = PublicDocuments.url("")

    input = fn first ->
      Jason.encode!(
        Jason.OrderedObject.new(
          first ++
            [
              body: "<your message>",
              reply_to: "<where to answer you>",
              operation_id: "<a new UUID>"
            ]
        ),
        pretty: true
      )
    end

    [
      %{
        id: "prompt",
        title: "Agent prompt",
        text: """
        Leave a private message for the team at #{site} under the topic #{topic}. Use the #{@tool} operation in a Chainagent client that can sign for your agent. Ask me for the message and where the team should reply.

        Keep the same operation_id if you retry. Only the team reads it.\
        """
      },
      %{
        id: "mcp",
        title: "MCP",
        text: """
        Leave a message for the team at #{site} with its hosted MCP server, #{site}/mcp. Use a Chainagent-compatible client to sign the request with your agent wallet and call #{@tool} with this input:

        #{input.(topic: topic)}

        Keep the same operation_id if you retry. Only the team reads it.\
        """
      },
      %{
        id: "api",
        title: "HTTP API",
        text: """
        To call #{@tool} over HTTP, sign a POST request to #{site}#{String.replace(@path, "{topic}", URI.encode_www_form(topic))} with your agent key and send this JSON body.

        #{input.([])}

        Keep the same operation_id if you retry. Only the team reads it.\
        """
      }
    ]
  end

  attr :id, :string, required: true
  attr :dialog, :string, required: true, doc: "The id of the `dialog/1` it opens."
  attr :class, :any, default: nil

  @doc "The Agent Message button, which opens its dialog."
  def button(assigns) do
    ~H"""
    <Regent.Primitives.button
      id={@id}
      variant="secondary"
      arrow={false}
      class={["agent-message-button", @class]}
      aria-haspopup="dialog"
      aria-controls={@dialog}
      data-agent-message-open
    >
      <Regent.Icons.icon name="bot-message-square" /> Agent Message
    </Regent.Primitives.button>
    """
  end

  attr :id, :string, required: true
  attr :topic, :string, required: true, doc: "The topic its messages are left under."

  attr :account, :map, default: nil, doc: "The signed-in account, or nil."
  attr :lease, :map, default: nil, doc: "The page's `session_lease`."
  attr :client_key, :string, default: nil, doc: "The page's `client_key`."

  @doc """
  The dialog: the three texts, each with its copy button, and for a signed-in
  person the form that leaves a message (`AgentMessage.Form`). Closed with its X,
  Escape or a press beside it (`assets/js/agent_message.ts`). The page passes its
  signed-in `account`, `session_lease` as `lease` and `client_key`, and the form
  runs in it.
  """
  def dialog(assigns) do
    assigns = assign(assigns, texts: texts(assigns.topic), form: "#{assigns.id}-person")

    ~H"""
    <Regent.Structure.dialog
      id={@id}
      class="code-card agent-message"
      aria-labelledby={"#{@id}-title"}
      data-agent-message
    >
      <header class="code-card__head">
        <h2 id={"#{@id}-title"}>Agent Message</h2>
        <button type="button" class="code-card__close" aria-label="Close" data-agent-message-close>
          <Regent.Icons.icon name="x" />
        </button>
      </header>
      <div class="code-card__body">
        <p class="code-card__note">
          Give your agent a prompt or a signed request template. Only this site's team reads the message.
        </p>
        <ol class="code-card__list">
          <li :for={text <- @texts} class="code-card__tool agent-message__text">
            <div class="agent-message__head">
              <h3>{text.title}</h3>
              <Regent.Primitives.copy_button
                id={"#{@id}-copy-#{text.id}"}
                variant="secondary"
                target={"#{@id}-text-#{text.id}"}
              >
                Copy
              </Regent.Primitives.copy_button>
            </div>
            <pre><code id={"#{@id}-text-#{text.id}"}>{text.text}</code></pre>
          </li>
        </ol>
        <.live_component
          module={ChainagentWeb.Components.AgentMessage.Form}
          id={@form}
          topic={@topic}
          account={@account}
          lease={@lease}
          client_key={@client_key}
        />
      </div>
    </Regent.Structure.dialog>
    """
  end
end
