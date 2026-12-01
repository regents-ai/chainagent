defmodule ChainagentWeb.ProductSurfacesTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  alias ChainagentWeb.{Capabilities, ProductMetadata, PublicDocuments}
  alias ChainagentWeb.Components.{AgentCopy, AutotakeParts, Reading}

  test "all four records offer a named hosted call, a CLI command and a prompt" do
    id = Ecto.UUID.generate()
    take_id = Ecto.UUID.generate()

    for {kind, tool, input, command} <- [
          {:chain, "chains_get", %{"chain" => id}, "chains get #{id}"},
          {:source, "sources_get", %{"source" => id}, "sources get #{id}"},
          {:take, "takes_get", %{"id" => id}, "takes get #{id}"},
          {:buzz, "buzz_list", %{"take_id" => take_id, "limit" => 100},
           "buzz list --take-id #{take_id} --limit 100"}
        ] do
      html =
        render_component(&AgentCopy.controls/1,
          id: "copy",
          kind: kind,
          record: %{id: id, take_id: take_id}
        )

      buttons = html |> LazyHTML.from_fragment() |> LazyHTML.query("#copy button")
      [cli, json, prompt] = LazyHTML.attribute(buttons, "data-copy-text")
      assert cli == "regents chainagent " <> command
      assert prompt =~ id
      assert String.to_existing_atom(tool) in Capabilities.hosted_tools()

      assert %{
               "method" => "tools/call",
               "params" => %{"name" => ^tool, "arguments" => %{"input" => ^input}}
             } = Jason.decode!(json)
    end
  end

  test "mention chips preserve punctuation and render the author's markup as text" do
    message = "<em>Read</em> @Kai, then @Rae!"

    html =
      render_component(&AutotakeParts.post_content/1, text: message) |> LazyHTML.from_fragment()

    assert html |> LazyHTML.query("p") |> LazyHTML.text() |> String.trim() == message
    assert Enum.map(LazyHTML.query(html, ".board-mention"), &LazyHTML.text/1) == ["@Kai", "@Rae"]
    assert Enum.empty?(LazyHTML.query(html, "em"))
  end

  test "Docs serves all ten story illustrations alongside its original reading headings without scripts" do
    html = render_component(&Reading.page/1, path: "/docs") |> LazyHTML.from_fragment()
    assert html |> LazyHTML.query("h1") |> LazyHTML.text() == "Docs"

    headings =
      for "## " <> heading <- String.split(File.read!("priv/public/docs.md"), "\n"), do: heading

    assert Enum.map(LazyHTML.query(html, ".reading__prose h2"), &LazyHTML.text/1) == headings

    for id <- ["new-users", "returning-users"] do
      assert Enum.count(LazyHTML.query(html, "##{id} ol > li.docs-story h3")) == 5
      assert Enum.count(LazyHTML.query(html, ~s(nav a[href="##{id}"]))) == 1
    end

    assert Enum.empty?(LazyHTML.query(html, ".reading__prose .docs-story, details .docs-story"))
    assert Enum.count(LazyHTML.query(html, ".docs-story__link[href] svg")) == 10
    images = html |> LazyHTML.query(".docs-story img") |> LazyHTML.attribute("src")

    assert images ==
             Enum.map(
               1..10,
               &("/images/docs/story-" <> String.pad_leading(to_string(&1), 2, "0") <> ".png")
             )
  end

  test "structured data follows the route and only published Takes advertise an article and Markdown" do
    for {path, type} <- [
          {"/", "SoftwareApplication"},
          {"/board", "Dataset"},
          {"/explore", "Dataset"},
          {"/agents", "WebAPI"},
          {"/buzz", "CollectionPage"},
          {"/inventory", "DataCatalog"}
        ] do
      meta = PublicDocuments.metadata(path, "Research", "Public evidence")
      graph = ProductMetadata.graph(path, meta, [])["@graph"]
      assert Enum.any?(graph, &(&1["@type"] == type and &1["url"] == meta.canonical))
    end

    take = %{
      id: Ecto.UUID.generate(),
      status: :draft,
      title: "Energy < supply",
      description: "Check a dated source.",
      published_at: ~U[2026-11-01 00:00:00Z]
    }

    path = "/takes/#{take.id}"
    assert ProductMetadata.take(take) == []
    refute PublicDocuments.metadata(path, "Take", "A private draft").markdown?
    nodes = ProductMetadata.take(%{take | status: :published})
    meta = PublicDocuments.metadata(path, take.title, take.description, nodes)
    assert meta.markdown?
    assert [%{"@type" => "AnalysisNewsArticle", "headline" => "Energy < supply"}] = nodes
  end
end
