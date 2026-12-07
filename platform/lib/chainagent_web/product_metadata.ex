defmodule ChainagentWeb.ProductMetadata do
  @moduledoc "Public facts from the page, serialized into the site's Schema.org graph."
  use Phoenix.Component

  alias ChainagentWeb.PublicDocuments

  def graph(path, metadata, page_nodes) do
    PublicDocuments.structured_data(nodes(path, metadata) ++ page_nodes)
  end

  attr :path, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :page_nodes, :list, required: true

  # The root layout is rendered once. Keep its public graph in step with shell navigation.
  def navigation(assigns) do
    metadata =
      PublicDocuments.metadata(
        assigns.path,
        assigns.title,
        assigns.description,
        assigns.page_nodes
      )

    assigns =
      assign(assigns,
        graph:
          Jason.encode!(graph(assigns.path, metadata, assigns.page_nodes), escape: :html_safe),
        metadata: metadata
      )

    ~H"""
    <span
      id="research-metadata"
      hidden
      phx-hook=".ResearchMetadata"
      data-graph={@graph}
      data-canonical={@metadata.canonical}
      data-markdown={@metadata.markdown? && PublicDocuments.markdown_path(@path)}
    ></span>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ResearchMetadata">
      export default {
        mounted() { this.updated() },
        updated() {
          const graph = document.head.querySelector('script[type="application/ld+json"]')
          const {canonical, markdown} = this.el.dataset
          if (graph) graph.textContent = this.el.dataset.graph
          document.head.querySelector('link[rel="canonical"]').href = canonical
          let alternate = document.head.querySelector('link[type="text/markdown"]')
          if (markdown) {
            if (!alternate) {
              alternate = document.createElement("link")
              alternate.rel = "alternate"
              alternate.type = "text/markdown"
              document.head.append(alternate)
            }
            alternate.href = markdown
          } else {
            alternate?.remove()
          }
        }
      }
    </script>
    """
  end

  defp nodes(path, metadata) do
    case path do
      "/" ->
        [
          node("SoftwareApplication", metadata, %{
            "name" => "Chainagent",
            "publisher" => %{"@id" => PublicDocuments.organization_id()},
            "sameAs" => ["https://github.com/regents-ai/chainagent"],
            "applicationCategory" => "Research application",
            "keywords" => ["causal research", "Input Lake", "paper portfolios"],
            "operatingSystem" => "Web",
            "featureList" => ["Public Cause & Effect Chains", "Input Lake", "Paper strategies"]
          })
        ]

      path when path in ["/agents", "/api"] ->
        [
          node("WebAPI", metadata, %{
            "@id" => PublicDocuments.url("/api/v1#api"),
            "documentation" => PublicDocuments.url("/api"),
            "termsOfService" => PublicDocuments.url("/terms"),
            "provider" => %{"@id" => PublicDocuments.organization_id()}
          })
        ]

      path when path in ["/explore", "/board"] ->
        resource = if path == "/explore", do: "chains", else: "takes"

        [
          Regent.StructuredData.dataset(%{
            name: metadata.title,
            description: metadata.description,
            url: metadata.canonical,
            downloads: [
              %{url: PublicDocuments.url("/api/v1/#{resource}"), format: "application/json"}
            ]
          })
        ]

      "/buzz" ->
        [
          node("CollectionPage", metadata, %{"relatedLink" => PublicDocuments.url("/api/v1/buzz")})
        ]

      "/inventory" ->
        [
          node("DataCatalog", metadata, %{
            "relatedLink" => PublicDocuments.url("/lake")
          })
        ]

      _other ->
        []
    end
  end

  defp node(type, metadata, fields) do
    Map.merge(
      %{
        "@type" => type,
        "@id" => metadata.canonical <> "#main",
        "url" => metadata.canonical,
        "name" => metadata.title,
        "description" => metadata.description,
        "inLanguage" => "en"
      },
      fields
    )
  end

  @doc "Only published Takes contribute to the public article graph."
  def take(%{status: :published} = take) do
    url = PublicDocuments.url("/takes/#{take.id}")

    [
      %{
        "@type" => "AnalysisNewsArticle",
        "@id" => url <> "#article",
        "url" => url,
        "headline" => take.title,
        "description" => take.description,
        "datePublished" => take.published_at,
        "mainEntityOfPage" => url
      }
    ]
  end

  def take(_other), do: []
end
