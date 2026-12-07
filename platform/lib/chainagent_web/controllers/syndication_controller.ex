defmodule ChainagentWeb.SyndicationController do
  @moduledoc "The day's public chain placements in JSON Feed 1.1."
  use ChainagentWeb, :controller

  alias Chainagent.Research
  alias ChainagentWeb.PublicDocuments

  plug :put_format, "json"
  plug ChainagentWeb.Plugs.LaunchGate

  def show(conn, _params) do
    case Research.read_feed(%{slice: :day, limit: 50}, actor: nil) do
      {:ok, %{items: items}} ->
        conn
        |> put_resp_header("cache-control", "public, max-age=60")
        |> put_resp_content_type("application/feed+json")
        |> json(%{
          version: "https://jsonfeed.org/version/1.1",
          title: "Chainagent Feed",
          description:
            "Sources placed on public Cause & Effect Chains today, ranked by the number of people who placed each.",
          home_page_url: PublicDocuments.url("/feed"),
          feed_url: PublicDocuments.url("/feed.json"),
          items: Enum.map(items, &entry/1)
        })

      {:error, _reason} ->
        conn
        |> put_status(:service_unavailable)
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("retry-after", "60")
        |> json(%{
          error: %{code: "chains_unavailable", message: "Public placements are unavailable."}
        })
    end
  end

  defp entry(%{item: source, last_placed_at: updated}) do
    %{
      id: PublicDocuments.url("/api/v1/sources/#{source.id}"),
      url: source.url,
      title: source.title || source.url,
      content_text: source.summary || source.excerpt || source.title || source.url,
      date_modified: updated
    }
  end
end
