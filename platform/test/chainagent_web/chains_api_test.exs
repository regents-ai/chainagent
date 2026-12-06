defmodule ChainagentWeb.ChainsApiTest do
  # An agent reading and building chains over signed HTTP (`/api/v1/chains`) and
  # the hosted MCP tools (`chains_*`, `sources_*`):
  # - a paired agent builds its person's chain with every change and reads it,
  #   its history and its person's chains back; anyone reads it once public, and
  #   finds it by a link it cites;
  # - two agents paired with one person add their own evidence to one chain;
  # - after its person signs in with no wallet, an agent reads and changes none of
  #   its person's chains through either door, and does again after a sign-in
  #   with one;
  # - a retry with the same operation_id and input answers the first change and
  #   changes nothing, through either door; the same operation_id with other input
  #   is idempotency_conflict, and a stale revision revision_conflict;
  # - an agent of another person reads none of a private chain, through a read,
  #   its history, a reference to it or a link it cites, and changes no chain of
  #   that person's;
  # - an agent attaches its person's public chain to another person's, changes its
  #   stance and detaches it, through either door: a retry answers the first, the
  #   same pair attached again answers the one there, the other chain's revision
  #   never moves, and the rules and the other chain's owner are refused; anyone
  #   reads the attachments and the counts with no sign-in;
  # - an attachment shows on every read only while both chains are public;
  # - anyone reads a source with whether the site could read its page, and a
  #   paired agent asks for one it couldn't to be read again, through either door;
  # - anyone reads the Lake and the Feed by slice, through either door, every source
  #   answering Jev's label, and input they cannot take is refused with its code;
  # - a paired agent brings a link to the Lake, sweeps the change stream, keeps an
  #   item for its person's chain or loose, places it, and lists its person's keeps,
  #   through either door: a retry answers the first change, what its person removed
  #   is refused, as are a loose or placed keep placed, and another person's agent
  #   reads, keeps and places nothing of this person's;
  # - anyone lists the markets and reads one with its hourly prices over a span
  #   of days, through either door; a paired agent ties its person's chain to one
  #   and unties it, a retry answering the first, and the chain read carries the
  #   market and each dated node's last price that day, an undated node none;
  #   another person's agent reads none of it on a private chain and ties nothing;
  # - a paired agent looks up possible items for its person's chain, keeps a found
  #   event and follows a found market, through either door: a lookup changes
  #   nothing, the paid search is not asked past the day's lookups or for another
  #   person's chain, and a retry answers the first change and asks Polymarket
  #   nothing.
  # The sign-in service is stubbed: it vouches for the wallet a request names when
  # the request carries the fixture proof. Each test calls from its own address.
  # The lookup's model is `Lookup`, a local server, and Polymarket is
  # `Polymarket`; no test calls the real ones.
  use ExUnit.Case, async: false

  defmodule Gone do
    # Every page these tests' sources link to: none, so each is read as unavailable.
    def request(:get, _url, _opts), do: {:ok, %{status: 404, headers: [], body: ""}}
  end

  defmodule Lookup do
    # The model a lookup asks: one dated event from one page its web search
    # returned, and the topic its markets are searched by. It tells the test it
    # was asked.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(test), do: test

    @impl true
    def call(conn, test) do
      {:ok, _body, conn} = Plug.Conn.read_body(conn)
      send(test, :model_asked)

      found = %{
        "topic" => "Harbour strike",
        "events" => [
          %{
            "title" => "Dock workers walked out",
            "on" => "2026-11-02",
            "url" => "https://news.example.com/strike",
            "publisher" => "Harbour Post"
          }
        ]
      }

      page = %{"url" => "https://news.example.com/strike", "title" => "Strike begins at the port"}

      answer = %{
        "choices" => [
          %{
            "message" => %{
              "content" => JSON.encode!(found),
              "annotations" => [%{"type" => "url_citation", "url_citation" => page}]
            }
          }
        ],
        "usage" => %{"cost" => 0.0125}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  defmodule Polymarket do
    # Polymarket's search finds one open market for the lookup's topic, its
    # markets by slug answer that market, and its outcome's price is 41% each
    # hour. It tells the caller what was asked. Every other page is gone.
    @moduledoc false

    def request(:get, url, _opts) do
      url = URI.parse(url)
      send(self(), {:polymarket, url.path})
      answer(url)
    end

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/public-search"}),
      do: json(%{"events" => [%{"markets" => [market()]}]})

    defp answer(%URI{host: "gamma-api.polymarket.com", path: "/markets"}), do: json([market()])

    defp answer(%URI{host: "clob.polymarket.com", path: "/prices-history", query: query}) do
      %{"startTs" => start, "endTs" => stop} = URI.decode_query(query)
      # The last three hours asked for: a start day and a price, quickly.
      stop = String.to_integer(stop)
      start = max(String.to_integer(start), stop - 3 * 3600)
      hours = for t <- div(start, 3600)..div(stop, 3600), t * 3600 >= start, do: t * 3600
      json(%{"history" => for(t <- hours, do: %{"t" => t, "p" => 0.41})})
    end

    defp answer(_page), do: {:ok, %{status: 404, headers: [], body: ""}}

    defp market do
      %{
        "slug" => "harbour-reopens",
        "question" => "Will the harbour reopen by December?",
        "active" => true,
        "closed" => false,
        "outcomes" => JSON.encode!(["Yes", "No"]),
        "clobTokenIds" => JSON.encode!(["111", "222"]),
        "endDate" => "2026-12-31T12:00:00Z"
      }
    end

    defp json(body),
      do:
        {:ok,
         %{status: 200, headers: [{"content-type", "application/json"}], body: JSON.encode!(body)}}
  end

  import Plug.Conn
  import Plug.Test
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.VerifiedSession
  alias Chainagent.{Limits, Repo}
  alias Chainagent.Research
  alias Chainagent.Research.{Market, MarketPrice}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    old = Application.fetch_env(:regent_agents, :req_options)
    Application.put_env(:regent_agents, :req_options, plug: {Req.Test, RegentAgents.Broker})

    on_exit(fn ->
      case old do
        {:ok, opts} -> Application.put_env(:regent_agents, :req_options, opts)
        :error -> Application.delete_env(:regent_agents, :req_options)
      end
    end)

    Req.Test.stub(RegentAgents.Broker, fn conn ->
      {:ok, body, conn} = read_body(conn)
      headers = Jason.decode!(body)["headers"]
      wallet = headers["x-agent-wallet-address"]

      Req.Test.json(conn, %{
        code: "http_envelope_valid",
        data: %{
          verified: true,
          walletAddress: wallet,
          agentBook: nil,
          agentRegistration: nil,
          principal: %{
            kind: "wallet",
            wallet_address: wallet,
            chain_id: 8453,
            audience: "chainagent"
          }
        }
      })
    end)

    {owner, owner_account} = person()
    {_stranger, stranger_account} = person()

    %{
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)},
      owner: owner,
      agent: paired_agent(owner_account),
      second: paired_agent(owner_account),
      stranger: paired_agent(stranger_account)
    }
  end

  test "a paired agent builds its person's chain with every change, and reads it back",
       %{from: from, agent: agent} do
    created =
      send!(from, agent, :post, "/api/v1/chains", %{
        title: "Port strike",
        claim: "The port strike raised prices.",
        mode: "thesis"
      })

    assert %{"outcome" => "accepted", "revision" => 0, "id" => chain, "chain_id" => chain} =
             created

    url = "https://news.example.com/strike?utm_source=feed"

    evidence =
      send!(from, agent, :post, "/api/v1/chains/#{chain}/evidence", %{
        title: "The strike began",
        event_on: "2026-03-01",
        sources: [%{url: url, title: "Strike report", first_hand: true}],
        expected_revision: 0
      })

    assert %{"outcome" => "accepted", "revision" => 1, "id" => evidence_id} = evidence

    point =
      send!(from, agent, :post, "/api/v1/chains/#{chain}/points", %{
        title: "Prices rose",
        event_on: "2026-03-10",
        expected_revision: 1
      })

    link =
      send!(from, agent, :post, "/api/v1/chains/#{chain}/links", %{
        from_node_id: evidence_id,
        to_node_id: point["id"],
        relation: "supports",
        expected_revision: 2
      })

    source =
      send!(from, agent, :post, "/api/v1/chains/#{chain}/nodes/#{evidence_id}/sources", %{
        url: "https://other.example.com/strike",
        title: "Second report",
        expected_revision: 3
      })

    assert %{"revision" => 4} = source

    assert %{"revision" => 5} =
             send!(from, agent, :patch, "/api/v1/chains/#{chain}/nodes/#{point["id"]}", %{
               comment: "Shipping costs doubled.",
               expected_revision: 4,
               reason: "Added the cost"
             })

    assert %{"revision" => 6} =
             send!(from, agent, :patch, "/api/v1/chains/#{chain}", %{
               description: "How one strike moved prices.",
               expected_revision: 5
             })

    assert %{"revision" => 7} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/publish", %{expected_revision: 6})

    # Publishing it again changes nothing.
    again =
      signed(from, agent, :post, "/api/v1/chains/#{chain}/publish", %{
        expected_revision: 7,
        operation_id: Ecto.UUID.generate()
      })

    assert {again.status, json(again)["error"]["code"]} == {409, "already_public"}

    shown = signed(from, agent, :get, "/api/v1/chains/#{chain}")
    assert shown.status == 200

    assert %{
             "chain" => %{
               "visibility" => "public",
               "revision" => 7,
               "mode" => "thesis",
               "description" => "How one strike moved prices.",
               "source_count" => 2,
               "first_on" => "2026-03-01",
               "last_on" => "2026-03-10",
               "nodes" => [
                 %{"kind" => "evidence", "citations" => [first, second], "via_agent_id" => via},
                 %{"kind" => "point", "comment" => "Shipping costs doubled."}
               ],
               "links" => [%{"relation" => "supports", "id" => link_id}]
             }
           } = json(shown)

    assert via == agent.agent_id
    assert link_id == link["id"]
    assert first["source"]["url"] == "https://news.example.com/strike"
    assert second["id"] == source["id"]

    assert %{"chains" => [%{"id" => ^chain}], "pagination" => %{"has_more" => false}} =
             json(public(from, "/api/v1/chains"))

    assert %{
             "source" => %{"url" => "https://news.example.com/strike"},
             "chains" => [%{"id" => ^chain}]
           } =
             json(public(from, "/api/v1/sources?url=" <> URI.encode_www_form(url)))

    assert %{"chains" => [%{"id" => ^chain, "visibility" => "public"}]} =
             read!(from, agent, :post, "/api/v1/chains/mine", %{})

    assert %{"revisions" => [%{"number" => 7} | _] = revisions} =
             read!(from, agent, :post, "/api/v1/chains/#{chain}/revisions", %{})

    assert Enum.map(revisions, & &1["number"]) == Enum.to_list(7..0//-1)

    assert %{"revision" => 8} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/unpublish", %{
               expected_revision: 7
             })

    again =
      signed(from, agent, :post, "/api/v1/chains/#{chain}/unpublish", %{
        expected_revision: 8,
        operation_id: Ecto.UUID.generate()
      })

    assert {again.status, json(again)["error"]["code"]} == {409, "already_private"}

    assert %{"revision" => 9} =
             send!(
               from,
               agent,
               :post,
               "/api/v1/chains/#{chain}/citations/#{first["id"]}/remove",
               %{
                 expected_revision: 8
               }
             )

    assert %{"revision" => 10} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/links/#{link_id}/remove", %{
               expected_revision: 9
             })

    assert %{"revision" => 11} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/nodes/#{point["id"]}/remove", %{
               expected_revision: 10
             })

    assert %{"revision" => 12} =
             send!(from, agent, :patch, "/api/v1/chains/#{chain}", %{
               description: nil,
               expected_revision: 11
             })

    assert %{
             "chain" => %{
               "visibility" => "private",
               "description" => nil,
               "title" => "Port strike",
               "nodes" => [%{"citations" => [_one]}],
               "links" => []
             }
           } = json(signed(from, agent, :get, "/api/v1/chains/#{chain}"))

    assert %{"chains" => []} = json(public(from, "/api/v1/chains"))
  end

  test "the hosted tools change and read a chain as HTTP does, with HTTP's refusals",
       %{from: from, agent: agent} do
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => chain}} =
             mcp(from, agent, "chains_create", %{
               title: "Port strike",
               claim: "The port strike raised prices.",
               operation_id: Ecto.UUID.generate()
             })

    point = %{
      chain: chain,
      title: "Prices rose",
      expected_revision: 0,
      operation_id: Ecto.UUID.generate()
    }

    assert %{
             "isError" => false,
             "structuredContent" => %{"outcome" => "accepted", "revision" => 1}
           } =
             mcp(from, agent, "chains_add_point", point)

    assert %{
             "isError" => false,
             "structuredContent" => %{"chain" => %{"nodes" => [%{"title" => "Prices rose"}]}}
           } =
             mcp(from, agent, "chains_get", %{chain: chain})

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_add_point", %{point | operation_id: Ecto.UUID.generate()})

    assert %{"code" => "revision_conflict", "revision" => 1} = Jason.decode!(text)["error"]

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_add_point", %{point | title: String.duplicate("a", 301)})

    assert %{"code" => "invalid_change", "details" => [%{"field" => "title"}]} =
             Jason.decode!(text)["error"]

    refused =
      signed(
        from,
        agent,
        :post,
        "/api/v1/chains/#{chain}/points",
        Map.delete(%{point | title: String.duplicate("a", 301)}, :chain)
      )

    assert refused.status == 422

    assert %{"code" => "invalid_change", "details" => [%{"field" => "title"}]} =
             json(refused)["error"]

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "sources_find", %{url: "not a link"})

    assert %{"code" => "invalid_url"} = Jason.decode!(text)["error"]

    assert json(public(from, "/api/v1/sources?url=nope")) |> get_in(["error", "code"]) ==
             "invalid_url"
  end

  test "two agents paired with one person each add their own evidence to one chain",
       %{from: from, agent: agent, second: second} do
    %{"id" => chain} =
      send!(from, agent, :post, "/api/v1/chains", %{
        title: "Port strike",
        claim: "The strike raised prices."
      })

    first = evidence_input("The strike began", 0)

    assert %{"revision" => 1} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/evidence", first)

    stale =
      signed(
        from,
        second,
        :post,
        "/api/v1/chains/#{chain}/evidence",
        evidence_input("Ships waited", 0)
      )

    assert stale.status == 409, stale.resp_body
    assert %{"code" => "revision_conflict", "revision" => 1} = json(stale)["error"]

    assert %{"revision" => 2} =
             send!(
               from,
               second,
               :post,
               "/api/v1/chains/#{chain}/evidence",
               evidence_input("Ships waited", 1)
             )

    assert %{"chain" => %{"nodes" => nodes}} =
             json(signed(from, second, :get, "/api/v1/chains/#{chain}"))

    assert Enum.map(nodes, &{&1["title"], &1["via_agent_id"]}) == [
             {"The strike began", agent.agent_id},
             {"Ships waited", second.agent_id}
           ]
  end

  test "an agent stops building its person's chains after a sign-in with no wallet, through either door, and builds again after one with a wallet",
       %{from: from, owner: owner, agent: agent} do
    %{"id" => chain} =
      send!(from, agent, :post, "/api/v1/chains", %{
        title: "Port strike",
        claim: "The strike raised prices."
      })

    [wallet] = owner.wallet_addresses

    session = %RegentPrivy.Session{
      app_id: "test-app",
      session_id: "test-session",
      privy_user_id: agent.privy_user_id,
      wallet_address: wallet,
      wallet_addresses: [wallet],
      linked_socials: [],
      issued_at: System.system_time(:second),
      expires_at: System.system_time(:second) + 3600
    }

    # The person signs in with no wallet linked: the account's wallet evidence is withdrawn.
    assert {:error, :missing_linked_wallet} =
             VerifiedSession.establish(%{session | wallet_address: nil, wallet_addresses: []})

    for refused <- [
          signed(from, agent, :post, "/api/v1/chains/mine", %{}),
          signed(
            from,
            agent,
            :post,
            "/api/v1/chains/#{chain}/evidence",
            evidence_input("The strike began", 0)
          )
        ] do
      assert refused.status == 403, refused.resp_body
      assert json(refused)["error"]["code"] == "person_not_here"
    end

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(
               from,
               agent,
               "chains_add_evidence",
               Map.put(evidence_input("The strike began", 0), :chain, chain)
             )

    assert Jason.decode!(text)["error"]["code"] == "person_not_here"
    # It reads as anyone does, so its person's private chain is not there for it.
    assert json(signed(from, agent, :get, "/api/v1/chains/#{chain}"))["error"]["code"] ==
             "chain_not_found"

    assert revision(chain) == 0

    assert {:ok, _account, []} = VerifiedSession.establish(session)

    assert %{"revision" => 1} =
             send!(
               from,
               agent,
               :post,
               "/api/v1/chains/#{chain}/evidence",
               evidence_input("The strike began", 0)
             )
  end

  test "a retry with the same operation_id answers the first change and changes nothing, through either door",
       %{from: from, agent: agent} do
    create = %{
      title: "Port strike",
      claim: "The strike raised prices.",
      operation_id: Ecto.UUID.generate()
    }

    first = signed(from, agent, :post, "/api/v1/chains", create)
    assert first.status == 201
    %{"id" => chain} = json(first)

    again = signed(from, agent, :post, "/api/v1/chains", create)
    assert again.status == 200
    assert json(again) == %{json(first) | "outcome" => "duplicate"}
    assert %{"chains" => [_one]} = read!(from, agent, :post, "/api/v1/chains/mine", %{})

    add = evidence_input("The strike began", 0)
    added = signed(from, agent, :post, "/api/v1/chains/#{chain}/evidence", add)
    assert added.status == 201

    for answer <- [
          signed(from, agent, :post, "/api/v1/chains/#{chain}/evidence", add) |> json(),
          mcp(from, agent, "chains_add_evidence", Map.put(add, :chain, chain))[
            "structuredContent"
          ]
        ] do
      assert answer == %{json(added) | "outcome" => "duplicate"}
    end

    assert revision(chain) == 1

    assert %{"chain" => %{"nodes" => [node]}} =
             json(signed(from, agent, :get, "/api/v1/chains/#{chain}"))

    # A source the node already cites, sent with a new operation_id, answers its
    # citation.
    [%{url: url}] = add.sources

    cited =
      signed(from, agent, :post, "/api/v1/chains/#{chain}/nodes/#{node["id"]}/sources", %{
        url: url,
        title: "Report",
        expected_revision: 1,
        operation_id: Ecto.UUID.generate()
      })

    assert cited.status == 200
    [citation] = node["citations"]

    assert json(cited) == %{
             "outcome" => "duplicate",
             "chain_id" => chain,
             "revision" => 1,
             "id" => citation["id"]
           }

    assert revision(chain) == 1

    reused =
      signed(from, agent, :post, "/api/v1/chains/#{chain}/evidence", %{
        add
        | title: "Another event"
      })

    assert reused.status == 409
    assert json(reused)["error"]["code"] == "idempotency_conflict"
    assert revision(chain) == 1
  end

  test "an agent of another person reads none of a private chain and changes no chain of that person's",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    url = "https://news.example.com/" <> Ecto.UUID.generate()
    private = chain!(owner, %{title: "Hidden", claim: "A private chain."})
    evidence!(private.id, owner, %{sources: [source(%{url: url})]})

    # A public chain referring to a chain that was public then and is private now.
    referenced = chain!(owner, %{title: "Was public", claim: "Public for a while."})
    {:ok, _published} = publish(referenced.id, owner)
    public_chain = chain!(owner, %{title: "Open", claim: "A public chain."})
    reference!(public_chain.id, owner, referenced.id)
    {:ok, _published} = publish(public_chain.id, owner)
    referenced = Research.get_chain!(referenced.id, actor: owner)

    {:ok, _private} =
      Research.unpublish_chain(referenced, %{expected_revision: referenced.revision},
        actor: owner
      )

    for path <- ["/api/v1/chains/#{private.id}", "/api/v1/chains/#{referenced.id}"] do
      read = signed(from, stranger, :get, path)
      assert read.status == 404
      assert json(read)["error"]["code"] == "chain_not_found"
    end

    history = signed(from, stranger, :post, "/api/v1/chains/#{private.id}/revisions", %{})
    assert history.status == 404

    assert %{"isError" => true} = mcp(from, stranger, "chains_get", %{chain: private.id})
    assert %{"isError" => true} = mcp(from, stranger, "chains_revisions", %{chain: private.id})

    assert %{"chain" => %{"nodes" => [%{"kind" => "chain", "referenced_chain" => nil}]}} =
             json(signed(from, stranger, :get, "/api/v1/chains/#{public_chain.id}"))

    assert %{"chain" => %{"nodes" => [%{"referenced_chain" => %{"title" => "Was public"}}]}} =
             json(signed(from, agent, :get, "/api/v1/chains/#{public_chain.id}"))

    assert %{"chains" => []} =
             json(public(from, "/api/v1/sources?url=" <> URI.encode_www_form(url)))

    assert %{"chains" => []} = read!(from, stranger, :post, "/api/v1/chains/mine", %{})

    # Stranger reading a published chain's revisions over HTTP or MCP sees ONLY public-snapshot
    # revisions and never pre-publication private draft revisions.
    %{"revisions" => stranger_http_revs} =
      read!(from, stranger, :post, "/api/v1/chains/#{public_chain.id}/revisions", %{})

    assert stranger_http_revs != []
    assert Enum.all?(stranger_http_revs, &(&1["snapshot"]["chain"]["visibility"] == "public"))

    assert %{"isError" => false, "structuredContent" => %{"revisions" => stranger_mcp_revs}} =
             mcp(from, stranger, "chains_revisions", %{chain: public_chain.id})

    assert stranger_mcp_revs != []

    assert Enum.all?(
             stranger_mcp_revs,
             &(&1["snapshot"]["chain"]["visibility"] == "public")
           )

    changes = [
      {"/api/v1/chains/#{private.id}/points", "chain_not_found", 404},
      {"/api/v1/chains/#{public_chain.id}/points", "not_chain_owner", 403}
    ]

    for {path, code, status} <- changes do
      refused =
        signed(from, stranger, :post, path, %{
          title: "Mine now",
          expected_revision: 0,
          operation_id: Ecto.UUID.generate()
        })

      assert refused.status == status
      assert json(refused)["error"]["code"] == code
    end

    %{"id" => own} =
      send!(from, stranger, :post, "/api/v1/chains", %{
        title: "Own",
        claim: "The stranger's chain."
      })

    refused =
      signed(from, stranger, :post, "/api/v1/chains/#{own}/references", %{
        referenced_chain_id: private.id,
        expected_revision: 0,
        operation_id: Ecto.UUID.generate()
      })

    assert refused.status == 422
    assert json(refused)["error"]["code"] == "referenced_chain_not_found"
    assert revision(private.id) == 1
  end

  test "an agent attaches its person's chain to another person's, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    target = chain!(owner)
    evidence!(target.id, owner)
    {:ok, _public} = publish(target.id, owner)
    at = revision(target.id)
    path = &"/api/v1/chains/#{&1}/attach"

    %{"id" => own} =
      send!(from, stranger, :post, "/api/v1/chains", %{
        title: "Doubt",
        claim: "The strike changed nothing."
      })

    attach = %{target: target.id, stance: "disputes", operation_id: Ecto.UUID.generate()}

    refused = signed(from, stranger, :post, path.(own), attach)

    assert {refused.status, json(refused)["error"]["code"], json(refused)["error"]["ids"]} ==
             {422, "not_public", [own]}

    send!(from, stranger, :post, "/api/v1/chains/#{own}/publish", %{expected_revision: 0})

    refused =
      signed(from, stranger, :post, path.(own), %{attach | operation_id: Ecto.UUID.generate()})

    assert {refused.status, json(refused)["error"]["code"]} == {422, "empty_chain"}

    send!(
      from,
      stranger,
      :post,
      "/api/v1/chains/#{own}/evidence",
      evidence_input("Prices fell", 1)
    )

    attached = signed(from, stranger, :post, path.(own), attach)
    assert attached.status == 201, attached.resp_body

    assert %{"outcome" => "accepted", "chain_id" => ^own, "revision" => 2, "id" => id} =
             json(attached)

    again = signed(from, stranger, :post, path.(own), attach)
    assert {again.status, json(again)} == {200, %{json(attached) | "outcome" => "duplicate"}}
    other = signed(from, stranger, :post, path.(own), %{attach | stance: "supports"})
    assert {other.status, json(other)["error"]["code"]} == {409, "idempotency_conflict"}

    repeat =
      send!(from, stranger, :post, path.(own), %{
        attach
        | stance: "supports",
          operation_id: Ecto.UUID.generate()
      })

    assert %{"outcome" => "duplicate", "id" => ^id} = repeat

    for {chain, input, status, code} <- [
          {own, %{attach | target: own}, 422, "same_chain"},
          {own, %{attach | target: Ecto.UUID.generate()}, 422, "target_not_found"},
          {target.id, %{attach | target: own}, 403, "not_chain_owner"}
        ] do
      refused =
        signed(from, stranger, :post, path.(chain), %{input | operation_id: Ecto.UUID.generate()})

      assert {refused.status, json(refused)["error"]["code"]} == {status, code}
    end

    assert revision(target.id) == at
    target_id = target.id

    assert %{
             "attachments" => [%{"id" => ^id, "stance" => "disputes", "chain" => %{"id" => ^own}}],
             "counts" => %{"supports" => 0, "disputes" => 1, "none" => 0}
           } =
             json(public(from, "/api/v1/chains/#{target.id}/attachments"))

    assert %{"attachments" => []} =
             json(public(from, "/api/v1/chains/#{target.id}/attachments?stance=supports"))

    assert %{"attachments" => [%{"id" => ^id, "target" => %{"id" => ^target_id}}]} =
             json(public(from, "/api/v1/chains/#{own}/attached-to"))

    tile = Enum.find(json(public(from, "/api/v1/chains"))["chains"], &(&1["id"] == target_id))
    assert %{"disputing_count" => 1, "supporting_count" => 0} = tile

    stance = %{chain: own, attachment: id, stance: "supports", operation_id: Ecto.UUID.generate()}

    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => ^id}} =
             mcp(from, stranger, "chains_set_stance", stance)

    assert %{"isError" => false, "structuredContent" => %{"outcome" => "duplicate", "id" => ^id}} =
             mcp(from, stranger, "chains_set_stance", stance)

    assert %{
             "isError" => false,
             "structuredContent" => %{"counts" => %{"supports" => 1, "disputes" => 0}}
           } = mcp(from, agent, "chains_attachments", %{chain: target.id})

    # The target's owner may neither change nor detach it.
    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_detach", %{
               chain: target.id,
               attachment: id,
               operation_id: Ecto.UUID.generate()
             })

    assert %{"code" => "attachment_not_found"} = Jason.decode!(text)["error"]

    assert %{"attachments" => [%{"id" => ^id}]} =
             read!(from, stranger, :post, "/api/v1/chains/attachments/mine", %{})

    detach = %{operation_id: Ecto.UUID.generate()}

    assert %{"outcome" => "accepted", "id" => ^id} =
             send!(
               from,
               stranger,
               :post,
               "/api/v1/chains/#{own}/attached-to/#{id}/detach",
               detach
             )

    assert %{"outcome" => "duplicate", "id" => ^id} =
             send!(
               from,
               stranger,
               :post,
               "/api/v1/chains/#{own}/attached-to/#{id}/detach",
               detach
             )

    gone =
      signed(from, stranger, :post, "/api/v1/chains/#{own}/attached-to/#{id}/stance", %{
        stance: "none",
        operation_id: Ecto.UUID.generate()
      })

    assert {gone.status, json(gone)["error"]["code"]} == {404, "attachment_not_found"}

    assert %{"attachments" => [], "counts" => %{"supports" => 0, "disputes" => 0, "none" => 0}} =
             json(public(from, "/api/v1/chains/#{target.id}/attachments"))

    assert revision(target.id) == at
  end

  test "an agent confirms its person's stance on a changed claim, and the target's owner hides it, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    target = chain!(owner)
    evidence!(target.id, owner)
    {:ok, _public} = publish(target.id, owner)

    %{"id" => own} =
      send!(from, stranger, :post, "/api/v1/chains", %{title: "Doubt", claim: "Prices fell."})

    send!(
      from,
      stranger,
      :post,
      "/api/v1/chains/#{own}/evidence",
      evidence_input("Prices fell", 0)
    )

    send!(from, stranger, :post, "/api/v1/chains/#{own}/publish", %{expected_revision: 1})

    %{"id" => id} =
      send!(from, stranger, :post, "/api/v1/chains/#{own}/attach", %{
        target: target.id,
        stance: "supports",
        operation_id: Ecto.UUID.generate()
      })

    listed = fn -> json(public(from, "/api/v1/chains/#{target.id}/attachments")) end

    # The claim sentence changes: the stance answers an earlier claim and is not counted.
    chain = Research.get_chain!(target.id, actor: owner)

    {:ok, _edited} =
      Research.edit_chain(
        chain,
        %{claim: "Prices rose sharply.", expected_revision: chain.revision},
        actor: owner
      )

    assert %{
             "attachments" => [%{"id" => ^id, "earlier_claim" => true, "hidden" => false}],
             "counts" => %{"supports" => 0}
           } = listed.()

    # Only its author confirms it, and a retry changes nothing.
    refused =
      mcp(from, agent, "chains_confirm_stance", %{
        chain: target.id,
        attachment: id,
        operation_id: Ecto.UUID.generate()
      })

    assert %{"isError" => true, "content" => [%{"text" => text}]} = refused
    assert %{"code" => "attachment_not_found"} = Jason.decode!(text)["error"]

    confirm = %{operation_id: Ecto.UUID.generate()}
    path = "/api/v1/chains/#{own}/attached-to/#{id}/confirm"
    assert %{"outcome" => "accepted", "id" => ^id} = send!(from, stranger, :post, path, confirm)
    assert %{"outcome" => "duplicate", "id" => ^id} = send!(from, stranger, :post, path, confirm)

    assert %{"attachments" => [%{"earlier_claim" => false}], "counts" => %{"supports" => 1}} =
             listed.()

    # The target's owner hides it: still listed for everyone, no longer counted.
    hide = %{chain: target.id, attachment: id, operation_id: Ecto.UUID.generate()}

    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => ^id}} =
             mcp(from, agent, "chains_hide_attachment", hide)

    assert %{
             "attachments" => [%{"id" => ^id, "hidden" => true, "stance" => "supports"}],
             "counts" => %{"supports" => 0}
           } =
             listed.()

    # Its author may not hide it, and still changes its stance.
    refused =
      signed(from, stranger, :post, "/api/v1/chains/#{own}/attachments/#{id}/hide", %{
        operation_id: Ecto.UUID.generate()
      })

    assert {refused.status, json(refused)["error"]["code"]} == {404, "attachment_not_found"}

    assert %{"outcome" => "accepted"} =
             send!(from, stranger, :post, "/api/v1/chains/#{own}/attached-to/#{id}/stance", %{
               stance: "disputes",
               operation_id: Ecto.UUID.generate()
             })

    assert %{"outcome" => "accepted", "id" => ^id} =
             send!(from, agent, :post, "/api/v1/chains/#{target.id}/attachments/#{id}/unhide", %{
               operation_id: Ecto.UUID.generate()
             })

    assert %{
             "attachments" => [%{"hidden" => false}],
             "counts" => %{"supports" => 0, "disputes" => 1}
           } =
             listed.()
  end

  test "an attachment shows on every surface only while both chains are public",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    target = chain!(owner)
    evidence!(target.id, owner)
    {:ok, _public} = publish(target.id, owner)

    %{"id" => own} =
      send!(from, stranger, :post, "/api/v1/chains", %{
        title: "Doubt",
        claim: "The strike changed nothing."
      })

    send!(
      from,
      stranger,
      :post,
      "/api/v1/chains/#{own}/evidence",
      evidence_input("Prices fell", 0)
    )

    send!(from, stranger, :post, "/api/v1/chains/#{own}/publish", %{expected_revision: 1})

    %{"id" => id} =
      send!(from, stranger, :post, "/api/v1/chains/#{own}/attach", %{
        target: target.id,
        stance: "supports"
      })

    shown = fn ->
      on = json(public(from, "/api/v1/chains/#{target.id}/attachments"))
      to = json(public(from, "/api/v1/chains/#{own}/attached-to"))
      %{"structuredContent" => mine} = mcp(from, stranger, "chains_my_attachments", %{})

      {Enum.map(on["attachments"] || [], & &1["id"]), on["counts"],
       Enum.map(to["attachments"] || [], & &1["id"]), Enum.map(mine["attachments"], & &1["id"])}
    end

    counts = %{"supports" => 1, "disputes" => 0, "none" => 0}
    assert shown.() == {[id], counts, [id], [id]}

    send!(from, stranger, :post, "/api/v1/chains/#{own}/unpublish", %{expected_revision: 2})
    hidden = public(from, "/api/v1/chains/#{target.id}/attachments")
    assert %{"attachments" => [], "counts" => %{"supports" => 0}} = json(hidden)

    assert {json(public(from, "/api/v1/chains/#{own}/attached-to"))["error"]["code"]} ==
             {"chain_not_found"}

    assert %{"structuredContent" => %{"attachments" => []}} =
             mcp(from, stranger, "chains_my_attachments", %{})

    send!(from, stranger, :post, "/api/v1/chains/#{own}/publish", %{expected_revision: 3})
    assert shown.() == {[id], counts, [id], [id]}

    {:ok, _private} =
      Research.unpublish_chain(
        Research.get_chain!(target.id, actor: owner),
        %{expected_revision: revision(target.id)},
        actor: owner
      )

    assert {json(public(from, "/api/v1/chains/#{target.id}/attachments"))["error"]["code"]} ==
             {"chain_not_found"}

    assert %{"attachments" => []} = json(public(from, "/api/v1/chains/#{own}/attached-to"))
    assert %{"isError" => true} = mcp(from, agent, "chains_attachments", %{chain: target.id})
  end

  test "anyone reads a source with whether the site could read it; a paired agent asks for one it couldn't to be read again",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    Application.put_env(:regent_http, :public_client, Gone)
    on_exit(fn -> Application.delete_env(:regent_http, :public_client) end)

    url = "https://gone-#{System.unique_integer([:positive])}.example.com/strike"
    chain = chain!(owner)
    evidence!(chain.id, owner, %{sources: [source(%{url: url})]})
    {:ok, _} = publish(chain.id, owner)
    id = Research.get_source_by_url!(url).id
    chain_id = chain.id

    assert %{"source" => %{"fetch_state" => "link_supplied", "read_at" => nil}} =
             json(public(from, "/api/v1/sources/#{id}"))

    Oban.drain_queue(queue: :source_reads)

    assert %{
             "source" => %{
               "id" => ^id,
               "fetch_state" => "unavailable",
               "unavailable_reason" => "not_found"
             },
             "chains" => [%{"id" => ^chain_id}]
           } = json(public(from, "/api/v1/sources/#{id}"))

    assert %{"source" => %{"fetch_state" => "unavailable"}} =
             json(public(from, "/api/v1/sources?url=" <> URI.encode_www_form(url)))

    assert %{"content" => [%{"text" => text}]} = mcp(from, agent, "sources_get", %{source: id})
    assert %{"source" => %{"fetch_state" => "unavailable"}} = Jason.decode!(text)

    # Sources are everyone's: an agent of another person asks as well.
    asked = signed(from, stranger, :post, "/api/v1/sources/#{id}/retry", %{})
    assert asked.status == 200, asked.resp_body

    assert %{"source" => %{"fetch_state" => "link_supplied", "unavailable_reason" => nil}} =
             json(asked)

    again = signed(from, agent, :post, "/api/v1/sources/#{id}/retry", %{})
    assert {again.status, json(again)["error"]["code"]} == {409, "source_not_unavailable"}

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "sources_retry", %{source: id})

    assert %{"code" => "source_not_unavailable"} = Jason.decode!(text)["error"]

    Oban.drain_queue(queue: :source_reads)
    assert %{"content" => [%{"text" => text}]} = mcp(from, agent, "sources_retry", %{source: id})
    assert %{"source" => %{"fetch_state" => "link_supplied"}} = Jason.decode!(text)

    missing = Ecto.UUID.generate()
    assert json(public(from, "/api/v1/sources/#{missing}"))["error"]["code"] == "source_not_found"

    assert json(signed(from, agent, :post, "/api/v1/sources/#{missing}/retry", %{}))["error"][
             "code"
           ] == "source_not_found"
  end

  test "anyone reads the Lake and the Feed through either door, with the label on every source",
       %{from: from, owner: owner, agent: agent} do
    n = System.unique_integer([:positive])

    stream =
      Ash.Seed.seed!(Chainagent.Research.Stream, %{
        name: "Harbour",
        url: "https://harbour-#{n}.example.com/feed"
      })

    item =
      Research.collect_source!(
        %{
          url: "https://harbour-#{n}.example.com/ships",
          title: "Ships queue",
          publisher: "Harbour",
          summary: "Twelve ships wait.",
          stream_id: stream.id
        },
        actor: %Chainagent.Actors.System{}
      )

    Repo.query!(
      """
      UPDATE chainagent_app.research_sources
      SET label = 'signal', label_reason = 'market_move', label_version = 1, label_basis = 'feed',
          label_model = 'jev-test', labelled_at = now(), label_asked_at = now()
      WHERE id = $1
      """,
      [Ecto.UUID.dump!(item.id)]
    )

    chain = chain!(owner)
    evidence!(chain.id, owner, %{sources: [%{url: item.url, title: item.title}]})
    {:ok, _} = publish(chain.id, owner)
    {id, chain_id, stream_id} = {item.id, chain.id, stream.id}

    assert %{
             "slice" => %{"size" => "hour", "starts_at" => _, "ends_at" => _},
             "counts" => %{"arrived" => 1, "hype" => 0, "fact" => 0, "signal" => 1},
             "items" => [
               %{
                 "id" => ^id,
                 "label" => "signal",
                 "label_reason" => "market_move",
                 "label_version" => 1,
                 "label_basis" => "feed",
                 "label_state" => "labelled",
                 "label_model" => "jev-test",
                 "labelled_at" => labelled_at,
                 "summary" => "Twelve ships wait.",
                 "stream" => %{"id" => ^stream_id, "name" => "Harbour"},
                 "public_chain_count" => 1
               }
             ],
             "pagination" => %{"has_more" => false, "next_cursor" => nil}
           } = json(public(from, "/api/v1/lake?stream=#{stream_id}"))

    assert labelled_at

    assert %{
             "slice" => %{"size" => "week"},
             "items" => [
               %{
                 "item" => %{"id" => ^id},
                 "people_count" => 1,
                 "chain_count" => 1,
                 "chains" => [%{"id" => ^chain_id}]
               }
             ]
           } = json(public(from, "/api/v1/lake/feed?slice=week"))

    # The hosted tools answer the same.
    assert %{"content" => [%{"text" => text}]} =
             mcp(from, agent, "lake_list", %{stream: stream_id, label: "signal"})

    assert %{"items" => [%{"id" => ^id}]} = Jason.decode!(text)
    assert %{"content" => [%{"text" => text}]} = mcp(from, agent, "lake_feed", %{slice: "day"})

    assert %{"items" => [%{"item" => %{"label_reason" => "market_move"}, "people_count" => 1}]} =
             Jason.decode!(text)

    # Every source answers its label, wherever it is read.
    assert %{"source" => %{"label" => "signal", "summary" => "Twelve ships wait."}} =
             json(public(from, "/api/v1/sources/#{id}"))

    for {path, code} <- [
          {"/api/v1/lake?slice=week", "invalid_slice"},
          {"/api/v1/lake?at=yesterday", "invalid_at"},
          {"/api/v1/lake?label=rumour", "invalid_label"},
          {"/api/v1/lake?stream=harbour", "invalid_stream"},
          {"/api/v1/lake?limit=0", "invalid_limit"},
          {"/api/v1/lake?after=nonsense", "invalid_cursor"},
          {"/api/v1/lake/feed?slice=month", "invalid_slice"},
          {"/api/v1/lake/feed?label=signal", "invalid_input"}
        ] do
      refused = public(from, path)
      assert {path, refused.status, json(refused)["error"]["code"]} == {path, 422, code}
    end

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "lake_list", %{slice: "week"})

    assert %{"code" => "invalid_slice"} = Jason.decode!(text)["error"]
  end

  test "a paired agent brings, sweeps, keeps, places and lists its person's keeps, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    chain = chain!(owner)
    url = "https://news.example.com/" <> Ecto.UUID.generate()

    # Bring publishes the link; bringing it again changes nothing.
    brought =
      signed(from, agent, :post, "/api/v1/lake/bring", %{url: url, title: "Strike report"})

    assert brought.status == 201
    assert %{"outcome" => "accepted", "source" => %{"id" => item, "url" => ^url}} = json(brought)

    assert %{"content" => [%{"text" => text}]} = mcp(from, agent, "lake_bring", %{url: url})
    assert %{"outcome" => "duplicate", "source" => %{"id" => ^item}} = Jason.decode!(text)

    # The change stream names it, and the next read resumes after it.
    %{"entries" => entries, "pagination" => %{"next_cursor" => cursor}} =
      read!(from, agent, :post, "/api/v1/lake/changes", %{})

    assert %{"kind" => "arrived", "item" => %{"id" => ^item}} = List.last(entries)

    assert %{"entries" => [], "pagination" => %{"next_cursor" => ^cursor, "has_more" => false}} =
             read!(from, agent, :post, "/api/v1/lake/changes", %{after: cursor})

    # Kept for the chain, then placed: a retry answers the first.
    keep = %{
      source: item,
      chain: chain.id,
      bearing: "contradicts",
      reason: "Bears on the claim",
      operation_id: Ecto.UUID.generate()
    }

    assert %{
             "outcome" => "accepted",
             "id" => keep_id,
             "bearing" => "contradicts",
             "node_id" => nil
           } =
             send!(from, agent, :post, "/api/v1/keeps", keep)

    place = %{expected_revision: 0, operation_id: Ecto.UUID.generate()}
    placed = send!(from, agent, :post, "/api/v1/keeps/#{keep_id}/place", place)

    assert %{"outcome" => "accepted", "id" => ^keep_id, "revision" => 1, "node_id" => node} =
             placed

    assert node

    assert send!(from, agent, :post, "/api/v1/keeps/#{keep_id}/place", place) == %{
             placed
             | "outcome" => "duplicate"
           }

    assert refused(
             signed(from, agent, :post, "/api/v1/keeps/#{keep_id}/place", %{
               place
               | operation_id: Ecto.UUID.generate()
             })
           ) == {409, "keep_placed"}

    # Kept and placed at once, through the hosted tools; a loose keep has nothing to be placed on.
    other =
      Research.collect_source!(
        %{url: "https://news.example.com/" <> Ecto.UUID.generate(), title: "Ships queue"},
        actor: %Chainagent.Actors.System{}
      )

    assert %{"content" => [%{"text" => text}]} =
             mcp(from, agent, "keeps_keep_and_place", %{
               source: other.id,
               chain: chain.id,
               bearing: "supports",
               reason: "Bears on the claim",
               expected_revision: 1,
               operation_id: Ecto.UUID.generate()
             })

    assert %{"outcome" => "accepted", "bearing" => "supports", "revision" => 2, "node_id" => _} =
             Jason.decode!(text)

    assert %{"content" => [%{"text" => text}]} =
             mcp(from, agent, "keeps_keep", %{
               source: other.id,
               reason: "Worth a look",
               operation_id: Ecto.UUID.generate()
             })

    assert %{"outcome" => "accepted", "id" => loose, "chain_id" => nil, "bearing" => nil} =
             Jason.decode!(text)

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "keeps_place", %{
               keep: loose,
               expected_revision: 2,
               operation_id: Ecto.UUID.generate()
             })

    assert %{"code" => "keep_loose"} = Jason.decode!(text)["error"]

    # Its person's keeps, newest first, of one state when asked.
    assert %{
             "keeps" => [%{"id" => ^loose, "item" => %{"id" => other_id}}, _, %{"id" => ^keep_id}]
           } =
             read!(from, agent, :post, "/api/v1/keeps/mine", %{})

    assert other_id == other.id

    assert %{"content" => [%{"text" => text}]} =
             mcp(from, agent, "keeps_mine", %{state: "kept", limit: 1})

    assert %{"keeps" => [%{"id" => ^loose}], "pagination" => %{"has_more" => true}} =
             Jason.decode!(text)

    assert refused(signed(from, agent, :post, "/api/v1/keeps/mine", %{state: "gone"})) ==
             {422, "invalid_state"}

    # What its person removed is never kept for that chain again.
    {:ok, _} = Research.remove_keep(Research.get_keep!(keep_id, actor: owner), actor: owner)

    assert refused(
             signed(from, agent, :post, "/api/v1/keeps", %{
               keep
               | operation_id: Ecto.UUID.generate()
             })
           ) == {409, "keep_removed"}

    # The stream tells it, after the item kept and placed through the hosted tools.
    %{"entries" => entries} = read!(from, agent, :post, "/api/v1/lake/changes", %{after: cursor})

    assert Enum.map(entries, &{&1["kind"], &1["item"]["id"]}) ==
             [{"arrived", other.id}, {"steered", item}]

    assert %{"keep" => %{"id" => ^keep_id, "state" => "removed", "node_id" => nil}} =
             List.last(entries)

    # Another person's agent reads, keeps and places nothing of this person's.
    assert %{"keeps" => []} = read!(from, stranger, :post, "/api/v1/keeps/mine", %{})

    assert refused(
             signed(from, stranger, :post, "/api/v1/keeps/#{loose}/place", %{
               expected_revision: 2,
               operation_id: Ecto.UUID.generate()
             })
           ) == {404, "keep_not_found"}

    assert refused(
             signed(from, stranger, :post, "/api/v1/keeps", %{
               keep
               | operation_id: Ecto.UUID.generate()
             })
           ) == {404, "chain_not_found"}

    assert refused(
             signed(from, stranger, :post, "/api/v1/chains/#{chain.id}/keeps", %{
               source: item,
               bearing: "supports",
               reason: "Bears on the claim",
               expected_revision: 2,
               operation_id: Ecto.UUID.generate()
             })
           ) == {404, "chain_not_found"}

    refute Enum.any?(
             read!(from, stranger, :post, "/api/v1/lake/changes", %{})["entries"],
             &(&1["kind"] == "steered")
           )
  end

  test "a chain's items for and against, through either door, public only once placed on a public chain",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    chain = chain!(owner)
    [placed, waiting, loose] = for title <- ~w(Placed Waiting Loose), do: lake_item!(title)

    assert %{"bearing" => "supports", "node_id" => node} =
             send!(from, agent, :post, "/api/v1/chains/#{chain.id}/keeps", %{
               source: placed.id,
               bearing: "supports",
               reason: "Bears on the claim",
               expected_revision: 0
             })

    assert %{"bearing" => "contradicts", "node_id" => nil} =
             send!(from, agent, :post, "/api/v1/keeps", %{
               source: waiting.id,
               chain: chain.id,
               bearing: "contradicts",
               reason: "Cuts against the claim"
             })

    # A keep for a chain needs its bearing; a loose keep takes none.
    for body <- [
          %{source: loose.id, chain: chain.id, reason: "Bears on the claim"},
          %{source: loose.id, bearing: "supports", reason: "Bears on the claim"}
        ] do
      assert refused(
               signed(
                 from,
                 agent,
                 :post,
                 "/api/v1/keeps",
                 Map.put(body, :operation_id, Ecto.UUID.generate())
               )
             ) == {422, "invalid_change"}
    end

    bearings = "/api/v1/chains/#{chain.id}/bearings"

    # Its person's agent reads both, the one not placed yet with no node.
    assert %{
             "bearing" => "supports",
             "items" => [%{"item" => %{"id" => placed_id}, "node_id" => ^node}]
           } =
             read!(from, agent, :post, bearings, %{bearing: "supports"})

    assert placed_id == placed.id

    assert %{"items" => [%{"item" => %{"id" => waiting_id}, "node_id" => nil}]} =
             read!(from, agent, :post, bearings, %{bearing: "contradicts"})

    assert waiting_id == waiting.id

    assert %{"chain" => %{"for" => %{"items" => [_]}, "against" => %{"items" => [_]}}} =
             read!(from, agent, :get, "/api/v1/chains/#{chain.id}", nil)

    assert %{"content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_bearings", %{chain: chain.id, bearing: "contradicts"})

    assert %{"items" => [%{"node_id" => nil}]} = Jason.decode!(text)

    assert refused(signed(from, agent, :post, bearings, %{bearing: "neither"})) ==
             {422, "invalid_bearing"}

    # Another person's agent reads nothing of a private chain.
    assert refused(signed(from, stranger, :post, bearings, %{bearing: "supports"})) ==
             {404, "chain_not_found"}

    # Once public, the placed item is read with its bearing; the one waiting stays private.
    {:ok, _} = publish(chain.id, owner)

    assert %{"items" => [%{"node_id" => ^node}]} =
             read!(from, stranger, :post, bearings, %{bearing: "supports"})

    assert %{"items" => []} = read!(from, stranger, :post, bearings, %{bearing: "contradicts"})

    assert %{"chain" => %{"for" => %{"items" => [_]}, "against" => %{"items" => []}}} =
             read!(from, stranger, :get, "/api/v1/chains/#{chain.id}", nil)
  end

  test "anyone reads the markets; a paired agent ties its person's chain to one and unties it, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    market =
      Ash.Seed.seed!(Market, %{
        venue: :polymarket,
        slug: "harbour-reopens",
        name: "Will the harbour reopen by December?",
        url: "https://polymarket.com/market/harbour-reopens",
        outcome: "Yes",
        token: "111"
      })

    for {hour, price} <- [
          {~U[2026-11-02 09:00:00Z], "40.00"},
          {~U[2026-11-02 23:00:00Z], "41.50"},
          {~U[2026-11-03 10:00:00Z], "55.00"}
        ],
        do: Ash.Seed.seed!(MarketPrice, %{market_id: market.id, hour: hour, price: price})

    id = market.id

    assert %{
             "markets" => [
               %{
                 "id" => ^id,
                 "venue" => "polymarket",
                 "unit" => "percent",
                 "outcome" => "Yes",
                 "latest_price" => "55.00",
                 "latest_hour" => "2026-11-03T10:00:00Z"
               }
             ]
           } = json(public(from, "/api/v1/markets"))

    assert %{"structuredContent" => %{"markets" => [%{"id" => ^id}]}} =
             mcp(from, agent, "markets_list", %{})

    day = [
      %{"hour" => "2026-11-02T09:00:00Z", "price" => "40.00"},
      %{"hour" => "2026-11-02T23:00:00Z", "price" => "41.50"}
    ]

    assert %{"market" => %{"id" => ^id}, "prices" => ^day} =
             json(public(from, "/api/v1/markets/#{id}?from=2026-11-02&to=2026-11-02"))

    assert %{"structuredContent" => %{"prices" => ^day}} =
             mcp(from, agent, "markets_get", %{market: id, from: "2026-11-02", to: "2026-11-02"})

    assert refused(public(from, "/api/v1/markets/#{Ecto.UUID.generate()}")) ==
             {404, "market_not_found"}

    assert refused(public(from, "/api/v1/markets/#{id}?from=2026-01-01&to=2026-11-02")) ==
             {422, "invalid_range"}

    # Tied over HTTP, a retry answering the first, and read back with each
    # dated node's price that day.
    chain = chain!(owner)
    evidence!(chain.id, owner, %{event_on: ~D[2026-11-02]})
    evidence!(chain.id, owner, %{title: "Undated"})
    tie = %{market: id, expected_revision: 2, operation_id: Ecto.UUID.generate()}

    assert %{"revision" => 3} =
             send!(from, agent, :post, "/api/v1/chains/#{chain.id}/market", tie)

    assert %{"revision" => 3} =
             send!(from, agent, :post, "/api/v1/chains/#{chain.id}/market", tie)

    assert %{"chain" => %{"revision" => 3, "market" => %{"id" => ^id}, "nodes" => nodes}} =
             json(signed(from, agent, :get, "/api/v1/chains/#{chain.id}"))

    assert Enum.sort(for node <- nodes, do: {node["event_on"], node["market_price"]}) == [
             {nil, nil},
             {"2026-11-02", %{"hour" => "2026-11-02T23:00:00Z", "price" => "41.50"}}
           ]

    # Another person's agent reads none of it and ties nothing.
    assert refused(signed(from, stranger, :get, "/api/v1/chains/#{chain.id}")) ==
             {404, "chain_not_found"}

    assert refused(
             signed(from, stranger, :post, "/api/v1/chains/#{chain.id}/market", %{
               tie
               | operation_id: Ecto.UUID.generate(),
                 expected_revision: 3
             })
           ) == {404, "chain_not_found"}

    # Untied through the hosted tools; a market not on the list is refused.
    assert %{"isError" => false, "structuredContent" => %{"revision" => 4}} =
             mcp(from, agent, "chains_untie_market", %{
               chain: chain.id,
               expected_revision: 3,
               operation_id: Ecto.UUID.generate()
             })

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_tie_market", %{
               chain: chain.id,
               market: Ecto.UUID.generate(),
               expected_revision: 4,
               operation_id: Ecto.UUID.generate()
             })

    assert %{"code" => "market_not_found"} = Jason.decode!(text)["error"]

    assert %{"chain" => %{"market" => nil}} =
             json(signed(from, agent, :get, "/api/v1/chains/#{chain.id}"))
  end

  test "a paired agent looks up items for its person's chain, keeps a found event and follows a found market, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    model =
      start_supervised!({Bandit, plug: {Lookup, self()}, ip: :loopback, port: 0, startup_log: false})

    {:ok, {_ip, port}} = ThousandIsland.listener_info(model)

    restore(
      :chainagent,
      :lookup,
      Keyword.merge(Application.fetch_env!(:chainagent, :lookup),
        endpoint: "http://127.0.0.1:#{port}/",
        api_key: "test-key"
      )
    )

    restore(:regent_http, :public_client, Polymarket)

    chain = chain!(owner)
    chain_id = chain.id
    look_up = "/api/v1/chains/#{chain_id}/look-up"

    event = %{
      "title" => "Dock workers walked out",
      "on" => "2026-11-02",
      "url" => "https://news.example.com/strike",
      "page_title" => "Strike begins at the port",
      "publisher" => "Harbour Post"
    }

    stream = %{
      "name" => "Will the harbour reopen by December?",
      "slug" => "harbour-reopens",
      "outcome" => "Yes",
      "url" => "https://polymarket.com/market/harbour-reopens",
      "listed" => false
    }

    # A lookup answers the same through either door and changes nothing.
    assert %{"events" => [^event], "streams" => [^stream]} =
             read!(from, agent, :post, look_up, %{words: "harbour strike"})

    assert %{"isError" => false, "structuredContent" => %{"events" => [^event], "streams" => [^stream]}} =
             mcp(from, agent, "chains_look_up", %{chain: chain_id, words: "harbour strike"})

    for _asked <- 1..2 do
      assert_received :model_asked
      assert_received {:polymarket, "/public-search"}
    end

    assert revision(chain_id) == 0

    # Words it cannot take, another person's chain, and a person past the day's
    # lookups, theirs and their agents' together, never reach the paid search.
    assert refused(signed(from, agent, :post, look_up, %{words: ""})) == {422, "invalid_words"}

    assert refused(signed(from, stranger, :post, look_up, %{words: "harbour strike"})) ==
             {404, "chain_not_found"}

    for _spent <- 1..40, do: Limits.spend(:chain_lookup, Limits.writer(owner))
    limited = signed(from, agent, :post, look_up, %{words: "harbour strike"})
    assert refused(limited) == {429, "too_many_requests"}
    assert [_seconds] = get_resp_header(limited, "retry-after")
    refute_received :model_asked

    # The found event is kept and placed as one change; a retry answers the
    # first and writes nothing, and the same page again is refused.
    keep_found = "/api/v1/chains/#{chain_id}/keeps/found"

    found =
      Map.merge(event, %{
        "bearing" => "supports",
        "reason" => "The walkout is the strike the claim names.",
        "expected_revision" => 0
      })
      |> Map.put(:operation_id, Ecto.UUID.generate())

    assert refused(signed(from, stranger, :post, keep_found, found)) == {404, "chain_not_found"}

    assert %{
             "outcome" => "accepted",
             "id" => keep,
             "chain_id" => ^chain_id,
             "bearing" => "supports",
             "revision" => 1,
             "node_id" => node
           } = send!(from, agent, :post, keep_found, found)

    assert %{"outcome" => "duplicate", "id" => ^keep, "node_id" => ^node, "revision" => 1} =
             send!(from, agent, :post, keep_found, found)

    assert refused(
             signed(from, agent, :post, keep_found, %{
               found
               | :operation_id => Ecto.UUID.generate(),
                 "expected_revision" => 1
             })
           ) == {422, "invalid_change"}

    assert %{"keeps" => [%{"id" => ^keep, "node_id" => ^node, "bearing" => "supports"}]} =
             read!(from, agent, :post, "/api/v1/keeps/mine", %{})

    assert %{
             "chain" => %{
               "revision" => 1,
               "nodes" => [
                 %{
                   "id" => ^node,
                   "kind" => "evidence",
                   "title" => "Dock workers walked out",
                   "event_on" => "2026-11-02",
                   "citations" => [%{"source" => %{"url" => "https://news.example.com/strike"}}]
                 }
               ]
             }
           } = json(signed(from, agent, :get, "/api/v1/chains/#{chain_id}"))

    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "revision" => 2}} =
             mcp(from, agent, "chains_keep_found", %{
               chain: chain_id,
               url: "https://ships.example.com/wait",
               page_title: "Ships wait",
               title: "Ships wait outside the harbour",
               on: "2026-11-05",
               bearing: "neither",
               reason: "Waiting ships show how far the strike reaches.",
               expected_revision: 1,
               operation_id: Ecto.UUID.generate()
             })

    # The found market is listed, read and followed as one Series; a retry
    # answers the first and asks Polymarket nothing, and another person's
    # agent lists and adds nothing.
    series_found = "/api/v1/chains/#{chain_id}/series/found"

    follow = %{
      slug: "harbour-reopens",
      outcome: "Yes",
      rise: "supports",
      expected_revision: 2,
      operation_id: Ecto.UUID.generate()
    }

    assert refused(signed(from, stranger, :post, series_found, follow)) == {404, "chain_not_found"}
    refute_received {:polymarket, _path}

    assert %{"outcome" => "accepted", "chain_id" => ^chain_id, "revision" => 3, "id" => series} =
             send!(from, agent, :post, series_found, follow)

    assert asked_polymarket() |> Enum.uniq() |> Enum.sort() == ["/markets", "/prices-history"]

    assert %{"outcome" => "duplicate", "revision" => 3, "id" => ^series} =
             send!(from, agent, :post, series_found, follow)

    refute_received {:polymarket, _path}

    assert %{
             "markets" => [
               %{
                 "id" => market,
                 "url" => "https://polymarket.com/market/harbour-reopens",
                 "outcome" => "Yes"
               }
             ]
           } = json(public(from, "/api/v1/markets"))

    assert %{"chain" => %{"nodes" => nodes}} =
             json(signed(from, agent, :get, "/api/v1/chains/#{chain_id}"))

    assert [
             %{
               "id" => ^series,
               "title" => "Will the harbour reopen by December?",
               "series" => %{"market" => %{"id" => ^market}, "rise" => "supports"}
             }
           ] = Enum.filter(nodes, &(&1["kind"] == "series"))

    # A market the site lists already is followed through the hosted tools with
    # no call to Polymarket; a new one past the person's listings for the day is
    # refused before Polymarket is asked.
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "revision" => 4}} =
             mcp(from, agent, "chains_add_found_series", %{
               chain: chain_id,
               slug: "harbour-reopens",
               outcome: "Yes",
               rise: "disputes",
               expected_revision: 3,
               operation_id: Ecto.UUID.generate()
             })

    refute_received {:polymarket, _path}

    for _spent <- 1..5, do: Limits.spend(:market_bring, Limits.writer(owner))

    past = %{follow | slug: "ferry-strike-ends", expected_revision: 4, operation_id: Ecto.UUID.generate()}
    assert refused(signed(from, agent, :post, series_found, past)) == {429, "too_many_requests"}
    refute_received {:polymarket, _path}
    assert revision(chain_id) == 4
  end

  # The paths the Polymarket stand-in was asked for since the last look.
  defp asked_polymarket do
    receive do
      {:polymarket, path} -> [path | asked_polymarket()]
    after
      0 -> []
    end
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end

  defp lake_item!(title) do
    Research.collect_source!(
      %{url: "https://news.example.com/" <> Ecto.UUID.generate(), title: title},
      actor: %Chainagent.Actors.System{}
    )
  end

  defp evidence_input(title, revision) do
    %{
      title: title,
      sources: [%{url: "https://news.example.com/" <> Ecto.UUID.generate(), title: "Report"}],
      expected_revision: revision,
      operation_id: Ecto.UUID.generate()
    }
  end

  # A signed change, with an operation_id when it has none, answered 200 or 201.
  defp send!(from, agent, method, path, body) do
    conn =
      signed(from, agent, method, path, Map.put_new(body, :operation_id, Ecto.UUID.generate()))

    assert conn.status in [200, 201], conn.resp_body
    json(conn)
  end

  defp read!(from, agent, method, path, body) do
    conn = signed(from, agent, method, path, body)
    assert conn.status == 200, conn.resp_body
    json(conn)
  end

  defp signed(from, agent, method, path, body \\ nil) do
    conn(method, path, body && Jason.encode!(body))
    |> Map.put(:remote_ip, from)
    |> then(&if(body, do: put_req_header(&1, "content-type", "application/json"), else: &1))
    |> put_req_header("x-siwa-signature", "fixture-proof")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> @endpoint.call([])
  end

  defp public(from, path) do
    conn(:get, path)
    |> Map.put(:remote_ip, from)
    |> @endpoint.call([])
  end

  defp mcp(from, agent, tool, input) do
    call = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "tools/call",
      "params" => %{"name" => tool, "arguments" => %{"input" => input}}
    }

    conn(:post, "/mcp", Jason.encode!(call))
    |> Map.put(:remote_ip, from)
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("x-siwa-signature", "fixture-proof")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> @endpoint.call([])
    |> json()
    |> Map.fetch!("result")
  end

  defp refused(conn), do: {conn.status, json(conn)["error"]["code"]}

  defp json(conn), do: Jason.decode!(conn.resp_body)
end
