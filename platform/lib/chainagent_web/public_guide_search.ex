defmodule ChainagentWeb.PublicGuideSearch do
  @moduledoc "Search and read the public guides published by this release."

  alias ChainagentWeb.{AgentGuides, AgentSkills, PublicDocuments}

  @reference_pages ~w(/api /docs/mcp /sandbox /docs/deprecation /pricing)
  @documents [
    %{
      path: "/docs.md",
      name: "Research and developer guide",
      description:
        "Read public chains, cite sources, use the Input Lake, compare paper Takes and use the HTTP API."
    },
    %{
      path: "/agents.md",
      name: "Pair a research agent",
      description:
        "Pair an agent, make a first public read and work on a person's research with their permission."
    },
    %{
      path: "/auth.md",
      name: "Authentication and pairing",
      description:
        "Use public reads, pair a SIWA wallet signer, check access and revoke an agent."
    },
    %{
      path: "/docs/operations.md",
      name: "Agent operations",
      description:
        "Look up each operation, its permissions, HTTP, CLI, browser and hosted MCP interfaces."
    }
  ]
  @stop_words ~w(a an and are at be can do does for from how i in is it me my of on or the this to what where which with)

  def guides do
    pages =
      for path <- @reference_pages ++ AgentGuides.paths() do
        [page_title: name, page_description: description] = PublicDocuments.page(path)
        %{name: name, description: description, path: PublicDocuments.markdown_path(path)}
      end

    @documents ++ pages ++ AgentSkills.product_guides()
  end

  def search(text, limit \\ 10)

  def search(text, limit)
      when is_binary(text) and byte_size(text) in 1..512 and is_integer(limit) and limit > 0 do
    words = text |> terms() |> Enum.uniq()

    if words == [] do
      []
    else
      question = " " <> Enum.join(words, " ") <> " "

      guides()
      |> Enum.map(&{rank(&1, words, question), &1})
      |> Enum.filter(fn {score, _guide} -> score > 0 end)
      |> Enum.sort_by(fn {score, guide} -> {-score, guide.path} end)
      |> Enum.take(min(limit, 20))
      |> Enum.map(&elem(&1, 1))
    end
  end

  def search(_text, _limit), do: []

  defp terms(text) do
    text
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}_]+/u, trim: true)
    |> Enum.reject(&(&1 in @stop_words))
  end

  defp rank(guide, words, question) do
    # A question naming a guide, such as "How do I pair Codex?", should open that guide first.
    title = " " <> Enum.join(terms(guide.name), " ") <> " "
    named = if String.contains?(question, title), do: 10, else: 0

    named + 5 * matches(guide.name, words) + 3 * matches(guide.description, words) +
      matches(markdown(guide.path), words)
  end

  defp matches(text, words) do
    text = String.downcase(text)
    Enum.count(words, &String.contains?(text, &1))
  end

  def read(path) do
    case Enum.find(guides(), &(&1.path == path)) do
      nil -> :error
      guide -> {:ok, Map.put(guide, :markdown, markdown(path))}
    end
  end

  def article(guide) do
    %{
      "@context" => "https://schema.org",
      "@type" => "TechArticle",
      "name" => guide.name,
      "description" => guide.description,
      "url" => PublicDocuments.url(guide.path)
    }
  end

  defp markdown("/agents.md"), do: PublicDocuments.agents()
  defp markdown("/auth.md"), do: PublicDocuments.auth()
  defp markdown("/docs/operations.md"), do: PublicDocuments.operations()
  defp markdown("/docs/deprecation.md"), do: PublicDocuments.deprecation()

  defp markdown("/agents/" <> _ = path),
    do:
      path
      |> String.replace_suffix("/index.md", "")
      |> PublicDocuments.reading_document()
      |> Map.fetch!(:markdown)

  defp markdown("/.well-known/agent-skills/" <> file) do
    {:ok, {_type, source}} = AgentSkills.fetch(file)
    source
  end

  defp markdown(path),
    do: PublicDocuments.reading_document(String.replace_suffix(path, ".md", "")).markdown
end
