defmodule ChainagentWeb.PublicPagesController do
  @moduledoc "Public documentation and discovery; no account or database reads."
  use ChainagentWeb, :controller
  alias ChainagentWeb.{AgentGuides, AgentSkills, Capabilities, PublicDocuments, Showcase}

  # The served HTTP contract, copied from contracts/ by `mix chainagent.sync_api_contract`.
  # The product CLI reads its major version and digest from two headers before it
  # changes anything; both come from the file itself, so a change to the contract
  # moves them together.
  @contract_file Application.app_dir(:chainagent, "priv/static/api-contract.openapiv3.yaml")
  @external_resource @contract_file
  @contract File.read!(@contract_file)
  [_, contract_major] = Regex.run(~r/^  version:\s*(\d+)\./m, @contract)
  @contract_major contract_major
  @contract_digest "sha256:" <> Base.encode16(:crypto.hash(:sha256, @contract), case: :lower)

  @doc "A public page as JSON, `{title, markdown}`: the `about` and `docs` tools and commands."
  def document(conn, _params) do
    %{title: title, markdown: markdown} = PublicDocuments.document(conn.assigns.document)
    send_cached(conn, "application/json", Jason.encode!(%{title: title, markdown: markdown}))
  end

  # Read only the same public pages that already answer Markdown on their HTML routes.
  def markdown(conn, _params) do
    path =
      case conn.request_path do
        "/index.md" -> "/"
        "/agents/" <> _ = path -> String.replace_suffix(path, "/index.md", "")
        "/takes/" <> _ = path -> String.replace_suffix(path, "/index.md", "")
        path -> String.replace_suffix(path, ".md", "")
      end

    cond do
      ChainagentWeb.Plugs.MarkdownNegotiation.served?(path) ->
        ChainagentWeb.Plugs.MarkdownNegotiation.serve(conn, path)

      document = PublicDocuments.reading_document(path) ->
        conn
        |> put_resp_header("link", ~s(<#{PublicDocuments.url(path)}>; rel="canonical"))
        |> send_cached("text/markdown", document.markdown)

      true ->
        raise ChainagentWeb.NotFoundError
    end
  end

  def deprecation(conn, _params),
    do: send_cached(conn, "text/markdown", PublicDocuments.deprecation())

  def agents_index(conn, _params),
    do: send_cached(conn, "text/plain", PublicDocuments.agents_index())

  def docs_index(conn, _params), do: send_cached(conn, "text/plain", PublicDocuments.docs_index())
  def auth(conn, _params), do: send_cached(conn, "text/markdown", PublicDocuments.auth())

  def operations(conn, _params),
    do: send_cached(conn, "text/markdown", PublicDocuments.operations())

  def agents(conn, _params), do: send_cached(conn, "text/markdown", PublicDocuments.agents())

  def build_skill(conn, _params),
    do: send_cached(conn, "text/markdown", PublicDocuments.build_skill())

  def skill_guide(conn, _params),
    do: send_cached(conn, "text/markdown", PublicDocuments.skill_guide())

  @doc "One agent's skill: the agent guide with that agent's Set up section added."
  def agent_skill_guide(conn, %{"agent" => slug}) do
    case AgentGuides.skill(slug) do
      nil -> raise ChainagentWeb.NotFoundError
      skill -> send_cached(conn, "text/markdown", skill)
    end
  end

  # Only the fixed table in AgentSkills answers; any other path is the site's 404.
  # The content type comes from that table too, never from the request.
  def agent_skill(conn, %{"path" => path}) do
    {conn, scope} =
      if Showcase.admits_pages?(conn),
        do: {Showcase.call(conn, :pages), :showcase},
        else: {conn, :product}

    case AgentSkills.fetch(Enum.join(path, "/"), scope) do
      {:ok, {type, body}} ->
        conn
        |> put_resp_header("access-control-allow-origin", "*")
        |> send_cached(type, body, if(type == "application/zip", do: nil, else: "utf-8"))

      :error ->
        raise ChainagentWeb.NotFoundError
    end
  end

  def openapi(conn, _params),
    do: send_cached(conn, "application/json", Jason.encode!(PublicDocuments.openapi()))

  def api_contract(conn, _params) do
    conn
    |> put_resp_header("x-regents-contract-major", @contract_major)
    |> put_resp_header("x-regents-contract-digest", @contract_digest)
    |> send_cached("application/yaml", @contract)
  end

  def llms(conn, _params), do: send_cached(conn, "text/plain", PublicDocuments.llms())

  def capabilities(conn, _params),
    do: send_cached(conn, "application/json", Jason.encode!(Capabilities.document()))

  def robots(conn, _params) do
    body =
      "User-agent: *\nAllow: /\n\nSitemap: #{PublicDocuments.url("/sitemap.xml")}\nSchemamap: #{PublicDocuments.url("/schemamap.xml")}\n"

    send_cached(conn, "text/plain", body)
  end

  def schema_map(conn, _params) do
    feed =
      "/feeds/docs.jsonl"
      |> PublicDocuments.url()
      |> Phoenix.HTML.html_escape()
      |> Phoenix.HTML.safe_to_string()

    xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:sf="http://schema.org/schemas/schemafeed/0.1">
      <url><loc>#{feed}</loc><sf:contentType>structuredData/schema.org</sf:contentType></url>
    </urlset>
    """

    send_cached(conn, "application/xml", xml)
  end

  def docs_feed(conn, _params) do
    alias ChainagentWeb.PublicGuideSearch

    lines =
      Enum.map(PublicGuideSearch.guides(), fn guide ->
        [Jason.encode_to_iodata!(PublicGuideSearch.article(guide)), "\n"]
      end)

    send_cached(conn, "application/x-jsonlines", lines)
  end

  def security(conn, _params), do: send_cached(conn, "text/plain", PublicDocuments.security_txt())

  # The IndexNow key, which proves the pages this site sends came from it
  # (Chainagent.IndexNow); not found while no key is set.
  def indexnow_key(conn, _params) do
    case Chainagent.IndexNow.key() do
      nil -> raise ChainagentWeb.NotFoundError
      key -> send_cached(conn, "text/plain", key)
    end
  end

  # The body is JSON built from this site's own addresses, sent as a linkset with
  # the RFC 9727 profile.
  def api_catalog(conn, _params) do
    type = ~s(application/linkset+json; profile="https://www.rfc-editor.org/info/rfc9727")

    conn
    |> put_resp_header("link", ~s(</.well-known/api-catalog>; rel="api-catalog"))
    |> send_discovery(type, PublicDocuments.api_catalog())
  end

  def ard_catalog(conn, _params),
    do: send_discovery(conn, "application/json", PublicDocuments.ard_catalog())

  def ai_catalog(conn, _params),
    do: send_discovery(conn, "application/ai-catalog+json", PublicDocuments.ai_catalog())

  def mcp_server_card(conn, _params),
    do: open_product_card(conn, &PublicDocuments.mcp_server_card/0)

  def public_research_mcp_server_card(conn, _params),
    do: open_product_card(conn, &PublicDocuments.public_research_mcp_server_card/0)

  defp open_product_card(conn, card) do
    if ChainagentWeb.Plugs.LaunchGate.app_surfaces_enabled?() do
      send_server_card(conn, card.())
    else
      raise ChainagentWeb.NotFoundError
    end
  end

  def guide_mcp_server_card(conn, _params),
    do: send_server_card(conn, PublicDocuments.guide_mcp_server_card())

  defp send_server_card(conn, card) do
    conn =
      conn
      |> put_resp_header("access-control-allow-origin", "*")
      |> put_resp_header("access-control-allow-methods", "GET, HEAD, OPTIONS")
      |> put_resp_header("access-control-allow-headers", "Content-Type, If-None-Match")
      |> put_resp_header("access-control-expose-headers", "ETag")

    if conn.method == "OPTIONS",
      do: send_resp(conn, 204, ""),
      else:
        send_cached(
          conn,
          "application/mcp-server-card+json",
          Jason.encode!(card),
          nil
        )
  end

  defp send_discovery(conn, type, document) do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> send_cached(type, Jason.encode!(document), nil)
  end

  # XML from fixed page paths; PublicDocuments.sitemap/0 escapes every location.
  def sitemap(conn, _params), do: send_cached(conn, "application/xml", PublicDocuments.sitemap())

  # Every public document and agent file is sent here. Each changes with a release
  # or with the server settings it reads at boot (llms.txt and agents.md name the
  # showcase and the Claude connector only while those are switched on), and is the
  # same for everyone who asks, so it carries a sha256 ETag of its body and a
  # five-minute public cache, and a caller that already holds this body gets 304
  # with no body. Like a static file, it is never a page: it carries
  # the endpoint's static headers. Nothing that varies by the signed-in person is
  # sent this way. Every type and body comes from this site's own tables, never
  # from the request.
  # sobelow_skip ["XSS.ContentType", "XSS.SendResp"]
  defp send_cached(conn, type, body, charset \\ "utf-8") do
    etag = ~s("#{Base.encode16(:crypto.hash(:sha256, body), case: :lower)}")

    conn =
      conn
      |> put_resp_header("etag", etag)
      |> put_resp_header("cache-control", "public, max-age=300")
      |> merge_resp_headers(ChainagentWeb.Endpoint.static_headers())

    if held?(conn, etag),
      do: send_resp(conn, 304, ""),
      else: conn |> put_resp_content_type(type, charset) |> send_resp(200, body)
  end

  # If-None-Match lists one or more tags, or `*`, and compares them weakly (RFC 9110),
  # so `W/"<tag>"` from a cache that compressed the body matches too.
  defp held?(conn, etag) do
    conn
    |> get_req_header("if-none-match")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.any?(&(String.trim(&1) in ["*", etag, "W/" <> etag]))
  end
end
