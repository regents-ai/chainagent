defmodule Chainagent.Research.CitationQuotesTest do
  # Invariant: citations may pin an exact passage from their source page:
  # - matching normalizes whitespace, quotes, dashes and casing purely (no model);
  #   paraphrases never match;
  # - script/style contents are excluded from visible page text;
  # - verification runs asynchronously on :source_reads, never inside the citation
  #   write transaction, reusing the initial Source.Retrieve fetch when fresh and
  #   verifying already-retrieved sources via Citation.Workers.VerifyQuote;
  # - older / unquoted citations stay neutral (nil quote_status, never "Unbacked");
  # - rendering shows verified quotes under the node and marks only non-matching
  #   supplied quotes as "Unbacked".
  use ExUnit.Case, async: false
  use Oban.Testing, repo: Chainagent.Repo, prefix: "chainagent_app"

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Research
  alias Chainagent.Research.{QuoteMatch, SourcePage}
  alias Chainagent.Research.Citation.Workers.VerifyQuote

  @endpoint ChainagentWeb.Endpoint

  defmodule QuoteSite do
    @page """
    <!doctype html>
    <html>
      <head>
        <title>Port reopen notice</title>
        <script>const hidden = "Secret script sentence never visible.";</script>
        <style>.banner { content: "Hidden style"; }</style>
      </head>
      <body>
        <article>
          <p>The harbour authority announced: “All twelve berths reopened at 08:00 — normal schedules resume.”</p>
          <p>Operators reported zero vessel damage.</p>
        </article>
      </body>
    </html>
    """

    def request(:get, url, opts) do
      send(self(), {:asked, url, opts})

      case URI.parse(url).path do
        "/article" ->
          {:ok, %{status: 200, headers: [{"content-type", "text/html; charset=utf-8"}], body: @page}}

        "/gone" ->
          {:ok, %{status: 404, headers: [], body: ""}}
      end
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    Application.put_env(:regent_http, :public_client, QuoteSite)
    on_exit(fn -> Application.delete_env(:regent_http, :public_client) end)

    %{site: "https://quote-#{System.unique_integer([:positive])}.example.com"}
  end

  test "QuoteMatch normalizes whitespace, quotes, dashes and case while rejecting paraphrases" do
    page = "The harbour authority announced: “All twelve berths reopened at 08:00 — normal schedules resume.”"

    assert QuoteMatch.match?(
             "All twelve berths   reopened at 08:00 - normal schedules resume.",
             page
           )

    assert QuoteMatch.match?(~s("all twelve berths reopened at 08:00"), page)
    refute QuoteMatch.match?("Twelve berths opened in the morning with regular service.", page)
    refute QuoteMatch.match?("", page)
    refute QuoteMatch.match?("   ", page)
  end

  test "SourcePage plain_text skips script and style blocks", %{site: site} do
    assert {:ok, page} = SourcePage.read(site <> "/article")
    assert QuoteMatch.match?("Operators reported zero vessel damage.", page.plain_text)
    refute QuoteMatch.match?("Secret script sentence never visible.", page.plain_text)
  end

  test "fresh quoted citations verify during Source.Retrieve, already-retrieved verify on :source_reads, and unquoted stay neutral",
       %{site: site} do
    {owner, _account} = person()
    chain = chain!(owner, %{title: "Port reopening"})
    url = site <> "/article"

    # 1. Fresh source with exact quote (straight quotes/spacing differing from page).
    node =
      evidence!(chain.id, owner, %{
        title: "Berths reopened",
        sources: [
          source(%{
            url: url,
            title: "Port reopen notice",
            quote: ~s("All twelve berths reopened at 08:00 - normal schedules resume.")
          })
        ]
      })

    [fresh] = Research.get_chain_for_display!(chain.id, actor: owner).nodes |> hd() |> Map.fetch!(:citations)
    assert fresh.quote_status == :pending
    assert fresh.quote_checked_at == nil

    # Drain :source_reads: Source.Retrieve reads once and verifies the pending quote immediately;
    # the queued VerifyQuote job cancels without fetching a second time.
    Oban.drain_queue(queue: :source_reads)
    asked = for {:asked, u, _} <- messages(), u == url, do: u
    assert length(asked) == 1

    verified = Research.get_citation!(fresh.id, actor: owner)
    assert verified.quote_status == :verified
    assert verified.quote_checked_at

    # 2. Already-retrieved source cited on a second node with a paraphrase -> VerifyQuote marks :unbacked.
    paraphrase_node =
      evidence!(chain.id, owner, %{
        title: "Paraphrased report",
        sources: [
          source(%{
            url: url,
            title: "Port reopen notice",
            quote: "Twelve docks were back open early in the morning."
          })
        ]
      })

    # 3. Unquoted citation stays neutral and queues no VerifyQuote job.
    unquoted_node =
      evidence!(chain.id, owner, %{
        title: "Unquoted report",
        sources: [source(%{url: url, title: "Port reopen notice"})]
      })

    assert [_only_paraphrase] = all_enqueued(worker: VerifyQuote)
    Oban.drain_queue(queue: :source_reads)

    display = Research.get_chain_for_display!(chain.id, actor: owner)
    by_node = Map.new(display.nodes, &{&1.id, hd(&1.citations)})

    assert by_node[node.id].quote_status == :verified
    assert by_node[paraphrase_node.id].quote_status == :unbacked
    assert by_node[paraphrase_node.id].quote_checked_at
    assert by_node[unquoted_node.id].quote == nil
    assert by_node[unquoted_node.id].quote_status == nil
    assert by_node[unquoted_node.id].quote_checked_at == nil

    # 4. Publish and verify page rendering + agent read parity.
    {:ok, _pub} = publish(chain.id, owner)

    agent = %Chainagent.Actors.Agent{
      agent_id: Ecto.UUID.generate(),
      wallet_address: "0x" <> String.duplicate("a", 40),
      name: "Quote Reader",
      pairing: :none
    }
    {:ok, %{chain: read_chain}} = Research.read_chain(%{chain: chain.id}, actor: agent)
    read_by_node = Map.new(read_chain.nodes, &{&1.id, hd(&1.citations)})
    assert read_by_node[node.id].quote_status == :verified
    assert read_by_node[paraphrase_node.id].quote_status == :unbacked
    assert read_by_node[unquoted_node.id].quote_status == nil

    conn =
      build_conn()
      |> put_req_header("accept", "text/html")
      |> Plug.Conn.put_private(:live_view_connect_info, %{})

    {:ok, view, html} = live(conn, "/chains/#{chain.id}")
    assert html =~ "All twelve berths reopened at 08:00"
    assert has_element?(view, ~s([data-quote-status="unbacked"]), "Unbacked")

    # Exactly one Unbacked badge: never shown on the verified quote or the unquoted citation.
    unbacked_count =
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s(.chain-source__quote-status[data-quote-status="unbacked"]))
      |> Enum.count()

    assert unbacked_count == 1
  end

  defp messages do
    receive do
      message -> [message | messages()]
    after
      0 -> []
    end
  end
end
