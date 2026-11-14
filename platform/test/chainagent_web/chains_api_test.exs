defmodule ChainagentWeb.ChainsApiTest do
  # An agent reading and building chains over signed HTTP (`/api/v1/chains`) and
  # the hosted MCP tools (`chains_*`, `sources_find`):
  # - a paired agent builds its person's chain with every change and reads it,
  #   its history and its person's chains back; anyone reads it once public, and
  #   finds it by a link it cites;
  # - two agents paired with one person add their own evidence to one chain;
  # - a retry with the same operation_id and input answers the first change and
  #   changes nothing, through either door; the same operation_id with other input
  #   is idempotency_conflict, and a stale revision revision_conflict;
  # - an agent of another person reads none of a private chain, through a read,
  #   its history, a reference to it or a link it cites, and changes no chain of
  #   that person's;
  # - an agent suggests to another person's public chain and reads its own
  #   suggestions back; the owner's agent finds the chain in its inbox, accepts
  #   one, credited to the sender, and dismisses another, through either door; a
  #   retry answers the first answer, and an answer to one already answered is
  #   not_open;
  # - a person sends 10 suggestions a day to one chain, then is told when to try
  #   again, while a retry still answers the first;
  # - an agent disputes a node and a link of another person's public chain, never
  #   its person's private one; anyone reads the chain's disputes; the owner's
  #   agent accepts one, credited to the sender with a contradicts link, and
  #   answers the other, through either door; a retry answers the first answer;
  #   the sender's agent withdraws only its person's own open dispute.
  # The sign-in service is stubbed: it vouches for the wallet a request names when
  # the request carries the fixture proof. Each test calls from its own address.
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test
  import Chainagent.ResearchFixtures

  alias Chainagent.Repo
  alias Chainagent.Research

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
          principal: %{kind: "wallet", wallet_address: wallet, chain_id: 8453, audience: "chainagent"}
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

    assert %{"outcome" => "accepted", "revision" => 0, "id" => chain, "chain_id" => chain} = created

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

    assert %{"source" => %{"url" => "https://news.example.com/strike"}, "chains" => [%{"id" => ^chain}]} =
             json(public(from, "/api/v1/sources?url=" <> URI.encode_www_form(url)))

    assert %{"chains" => [%{"id" => ^chain, "visibility" => "public"}]} =
             read!(from, agent, :post, "/api/v1/chains/mine", %{})

    assert %{"revisions" => [%{"number" => 7} | _] = revisions} =
             read!(from, agent, :post, "/api/v1/chains/#{chain}/revisions", %{})

    assert Enum.map(revisions, & &1["number"]) == Enum.to_list(7..0//-1)

    assert %{"revision" => 8} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/unpublish", %{expected_revision: 7})

    assert %{"revision" => 9} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/citations/#{first["id"]}/remove", %{
               expected_revision: 8
             })

    assert %{"revision" => 10} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/links/#{link_id}/remove", %{
               expected_revision: 9
             })

    assert %{"revision" => 11} =
             send!(from, agent, :post, "/api/v1/chains/#{chain}/nodes/#{point["id"]}/remove", %{
               expected_revision: 10
             })

    assert %{"revision" => 12} =
             send!(from, agent, :patch, "/api/v1/chains/#{chain}", %{description: nil, expected_revision: 11})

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

    point = %{chain: chain, title: "Prices rose", expected_revision: 0, operation_id: Ecto.UUID.generate()}

    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "revision" => 1}} =
             mcp(from, agent, "chains_add_point", point)

    assert %{"isError" => false, "structuredContent" => %{"chain" => %{"nodes" => [%{"title" => "Prices rose"}]}}} =
             mcp(from, agent, "chains_get", %{chain: chain})

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_add_point", %{point | operation_id: Ecto.UUID.generate()})

    assert %{"code" => "revision_conflict", "revision" => 1} = Jason.decode!(text)["error"]

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "chains_add_point", %{point | title: String.duplicate("a", 301)})

    assert %{"code" => "invalid_change", "details" => [%{"field" => "title"}]} =
             Jason.decode!(text)["error"]

    refused = signed(from, agent, :post, "/api/v1/chains/#{chain}/points", Map.delete(%{point | title: String.duplicate("a", 301)}, :chain))
    assert refused.status == 422
    assert %{"code" => "invalid_change", "details" => [%{"field" => "title"}]} = json(refused)["error"]

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, agent, "sources_find", %{url: "not a link"})

    assert %{"code" => "invalid_url"} = Jason.decode!(text)["error"]
    assert json(public(from, "/api/v1/sources?url=nope")) |> get_in(["error", "code"]) == "invalid_url"
  end

  test "two agents paired with one person each add their own evidence to one chain",
       %{from: from, agent: agent, second: second} do
    %{"id" => chain} = send!(from, agent, :post, "/api/v1/chains", %{title: "Port strike", claim: "The strike raised prices."})

    first = evidence_input("The strike began", 0)
    assert %{"revision" => 1} = send!(from, agent, :post, "/api/v1/chains/#{chain}/evidence", first)

    stale = signed(from, second, :post, "/api/v1/chains/#{chain}/evidence", evidence_input("Ships waited", 0))
    assert stale.status == 409, stale.resp_body
    assert %{"code" => "revision_conflict", "revision" => 1} = json(stale)["error"]

    assert %{"revision" => 2} =
             send!(from, second, :post, "/api/v1/chains/#{chain}/evidence", evidence_input("Ships waited", 1))

    assert %{"chain" => %{"nodes" => nodes}} = json(signed(from, second, :get, "/api/v1/chains/#{chain}"))

    assert Enum.map(nodes, &{&1["title"], &1["via_agent_id"]}) == [
             {"The strike began", agent.agent_id},
             {"Ships waited", second.agent_id}
           ]
  end

  test "a retry with the same operation_id answers the first change and changes nothing, through either door",
       %{from: from, agent: agent} do
    create = %{title: "Port strike", claim: "The strike raised prices.", operation_id: Ecto.UUID.generate()}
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
          mcp(from, agent, "chains_add_evidence", Map.put(add, :chain, chain))["structuredContent"]
        ] do
      assert answer == %{json(added) | "outcome" => "duplicate"}
    end

    assert revision(chain) == 1
    assert %{"chain" => %{"nodes" => [node]}} = json(signed(from, agent, :get, "/api/v1/chains/#{chain}"))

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
    assert json(cited) == %{"outcome" => "duplicate", "chain_id" => chain, "revision" => 1, "id" => citation["id"]}
    assert revision(chain) == 1

    reused = signed(from, agent, :post, "/api/v1/chains/#{chain}/evidence", %{add | title: "Another event"})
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
    {:ok, _private} = Research.unpublish_chain(referenced, %{expected_revision: referenced.revision}, actor: owner)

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

    assert %{"chains" => []} = json(public(from, "/api/v1/sources?url=" <> URI.encode_www_form(url)))
    assert %{"chains" => []} = read!(from, stranger, :post, "/api/v1/chains/mine", %{})

    changes = [
      {"/api/v1/chains/#{private.id}/points", "chain_not_found", 404},
      {"/api/v1/chains/#{public_chain.id}/points", "not_chain_owner", 403}
    ]

    for {path, code, status} <- changes do
      refused = signed(from, stranger, :post, path, %{title: "Mine now", expected_revision: 0, operation_id: Ecto.UUID.generate()})
      assert refused.status == status
      assert json(refused)["error"]["code"] == code
    end

    %{"id" => own} = send!(from, stranger, :post, "/api/v1/chains", %{title: "Own", claim: "The stranger's chain."})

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

  test "an agent suggests to another person's chain, and the owner's agent answers, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    chain = chain!(owner)
    cause = evidence!(chain.id, owner, %{event_on: ~D[2026-03-01]})
    {:ok, _public} = publish(chain.id, owner)
    at = revision(chain.id)
    path = "/api/v1/chains/#{chain.id}/suggestions"

    suggestion = %{
      title: "Ships waited offshore",
      url: "https://news.example.com/" <> Ecto.UUID.generate(),
      event_on: "2026-03-05",
      place_node_id: cause.id,
      place_relation: "supports",
      reason: "It shows what the strike did.",
      operation_id: Ecto.UUID.generate()
    }

    sent = signed(from, stranger, :post, path <> "/evidence", suggestion)
    assert sent.status == 201, sent.resp_body
    assert %{"outcome" => "accepted", "revision" => ^at, "id" => id} = json(sent)
    again = signed(from, stranger, :post, path <> "/evidence", suggestion)
    assert {again.status, json(again)} == {200, %{json(sent) | "outcome" => "duplicate"}}
    assert revision(chain.id) == at

    assert %{"suggestions" => [%{"id" => ^id, "state" => "open", "already_here" => false}]} =
             read!(from, stranger, :post, "/api/v1/chains/suggestions/mine", %{})

    chain_id = chain.id
    assert %{"chains" => [%{"id" => ^chain_id, "open_suggestion_count" => 1}]} = read!(from, agent, :post, "/api/v1/chains/inbox", %{})
    assert %{"suggestions" => [%{"id" => ^id, "reason" => "It shows what the strike did."}]} = read!(from, agent, :post, path, %{})

    accept = %{expected_revision: at, operation_id: Ecto.UUID.generate()}
    refused = signed(from, stranger, :post, "#{path}/#{id}/accept", accept)
    assert {refused.status, json(refused)["error"]["code"]} == {403, "not_chain_owner"}

    accepted = signed(from, agent, :post, "#{path}/#{id}/accept", accept)
    assert accepted.status == 201, accepted.resp_body
    assert %{"outcome" => "accepted", "revision" => next, "id" => node_id} = json(accepted)
    assert next == at + 1
    again = signed(from, agent, :post, "#{path}/#{id}/accept", accept)
    assert {again.status, json(again)} == {200, %{json(accepted) | "outcome" => "duplicate"}}

    late = signed(from, agent, :post, "#{path}/#{id}/accept", %{expected_revision: next, operation_id: Ecto.UUID.generate()})
    assert {late.status, json(late)["error"]["code"]} == {409, "not_open"}
    assert revision(chain.id) == next

    assert %{"chain" => %{"nodes" => nodes, "links" => [link]}} = json(signed(from, stranger, :get, "/api/v1/chains/#{chain.id}"))
    assert %{"contributor" => %{"wallet" => wallet}, "citations" => [%{"contributor" => %{"wallet" => wallet}}]} = Enum.find(nodes, &(&1["id"] == node_id))
    assert %{"from_node_id" => ^node_id, "relation" => "supports", "contributor" => %{"wallet" => ^wallet}} = link
    assert %{"contributor" => nil} = Enum.find(nodes, &(&1["id"] == cause.id))

    link = %{chain: chain.id, from_node_id: cause.id, to_node_id: node_id, relation: "related", reason: "They go together.", operation_id: Ecto.UUID.generate()}
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => linked}} = mcp(from, stranger, "chains_suggest_link", link)
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "duplicate", "id" => ^linked}} = mcp(from, stranger, "chains_suggest_link", link)

    dismiss = %{chain: chain.id, suggestion: linked, answer: "Not this one.", operation_id: Ecto.UUID.generate()}
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => ^linked}} = mcp(from, agent, "chains_dismiss_suggestion", dismiss)

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, stranger, "chains_withdraw_suggestion", %{chain: chain.id, suggestion: linked, operation_id: Ecto.UUID.generate()})

    assert %{"code" => "not_open"} = Jason.decode!(text)["error"]
    assert %{"suggestions" => [%{"state" => "accepted"}, %{"state" => "dismissed", "answer" => "Not this one."}]} = read!(from, stranger, :post, "/api/v1/chains/suggestions/mine", %{}) |> Map.update!("suggestions", &Enum.sort_by(&1, fn s -> s["state"] end))
    assert revision(chain.id) == next

    hidden =
      signed(from, stranger, :post, "/api/v1/chains/#{chain!(owner).id}/suggestions/links", %{
        Map.delete(link, :chain)
        | operation_id: Ecto.UUID.generate()
      })

    assert {hidden.status, json(hidden)["error"]["code"]} == {404, "chain_not_found"}
  end

  test "a person sends 10 suggestions a day to one chain, then is told when to try again",
       %{from: from, owner: owner, stranger: stranger} do
    [chain, other] =
      for _ <- 1..2 do
        chain = chain!(owner)
        {:ok, _public} = publish(chain.id, owner)
        chain
      end

    input = fn ->
      %{title: "Report", url: "https://news.example.com/" <> Ecto.UUID.generate(), reason: "It belongs.", operation_id: Ecto.UUID.generate()}
    end

    sent = for _ <- 1..10, do: input.()
    for one <- sent, do: assert(%{"outcome" => "accepted"} = send!(from, stranger, :post, "/api/v1/chains/#{chain.id}/suggestions/evidence", one))

    refused = signed(from, stranger, :post, "/api/v1/chains/#{chain.id}/suggestions/evidence", input.())
    assert refused.status == 429
    assert %{"code" => "too_many_requests", "retry_after" => seconds} = json(refused)["error"]
    assert get_resp_header(refused, "retry-after") == [Integer.to_string(seconds)]

    assert %{"outcome" => "duplicate"} = send!(from, stranger, :post, "/api/v1/chains/#{chain.id}/suggestions/evidence", List.last(sent))
    assert %{"outcome" => "accepted"} = send!(from, stranger, :post, "/api/v1/chains/#{other.id}/suggestions/evidence", input.())
  end

  test "an agent disputes a node and a link, and the owner's agent answers both, through either door",
       %{from: from, owner: owner, agent: agent, stranger: stranger} do
    chain = chain!(owner)
    cause = evidence!(chain.id, owner, %{event_on: ~D[2026-03-01]})
    effect = evidence!(chain.id, owner, %{event_on: ~D[2026-03-09]})
    link = link!(chain.id, owner, cause, effect, :led_to)
    {:ok, _public} = publish(chain.id, owner)
    at = revision(chain.id)
    path = "/api/v1/chains/#{chain.id}"

    dispute = %{
      url: "https://news.example.com/" <> Ecto.UUID.generate(),
      title: "Harbour log",
      reason: "The strike began a week later.",
      operation_id: Ecto.UUID.generate()
    }

    sent = signed(from, stranger, :post, "#{path}/nodes/#{cause.id}/disputes", dispute)
    assert sent.status == 201, sent.resp_body
    assert %{"outcome" => "accepted", "revision" => ^at, "id" => on_node} = json(sent)
    again = signed(from, stranger, :post, "#{path}/nodes/#{cause.id}/disputes", dispute)
    assert {again.status, json(again)} == {200, %{json(sent) | "outcome" => "duplicate"}}

    on_link_input = %{chain: chain.id, link: link.id, url: "https://news.example.com/" <> Ecto.UUID.generate(), title: "Price index", reason: "Prices held.", operation_id: Ecto.UUID.generate()}
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => on_link}} = mcp(from, stranger, "chains_dispute_link", on_link_input)
    assert revision(chain.id) == at

    assert %{"disputes" => [%{"id" => ^on_node, "state" => "open", "node_id" => node_id, "source" => %{"title" => "Harbour log"}}, %{"id" => ^on_link, "link_id" => link_id}]} =
             read!(from, agent, :post, "#{path}/disputes", %{})

    assert {node_id, link_id} == {cause.id, link.id}
    assert %{"disputes" => [%{"id" => ^on_link}]} = read!(from, stranger, :post, "#{path}/disputes", %{link: link.id})
    assert %{"disputes" => [_, _]} = read!(from, stranger, :post, "/api/v1/chains/disputes/mine", %{})

    chain_id = chain.id
    assert %{"chains" => [%{"id" => ^chain_id, "open_dispute_count" => 2}]} = read!(from, agent, :post, "/api/v1/chains/inbox", %{})
    assert %{"chain" => %{"open_dispute_count" => 2, "links" => [%{"open_dispute_count" => 1}]}} = read!(from, stranger, :get, path, nil)

    accept = %{expected_revision: at, operation_id: Ecto.UUID.generate()}
    refused = signed(from, stranger, :post, "#{path}/disputes/#{on_node}/accept", accept)
    assert {refused.status, json(refused)["error"]["code"]} == {403, "not_chain_owner"}

    accepted = signed(from, agent, :post, "#{path}/disputes/#{on_node}/accept", accept)
    assert accepted.status == 201, accepted.resp_body
    assert %{"outcome" => "accepted", "revision" => next, "id" => made} = json(accepted)
    assert next == at + 1
    again = signed(from, agent, :post, "#{path}/disputes/#{on_node}/accept", accept)
    assert {again.status, json(again)} == {200, %{json(accepted) | "outcome" => "duplicate"}}

    assert %{"chain" => %{"nodes" => nodes, "links" => links}} = read!(from, stranger, :get, path, nil)
    assert %{"contributor" => %{"wallet" => _}, "title" => "Harbour log"} = Enum.find(nodes, &(&1["id"] == made))
    cause_id = cause.id
    assert Enum.any?(links, &match?(%{"from_node_id" => ^made, "to_node_id" => ^cause_id, "relation" => "contradicts"}, &1))

    reply = %{chain: chain.id, dispute: on_link, answer: "The index is for another port.", answer_node_id: effect.id, operation_id: Ecto.UUID.generate()}
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "accepted", "id" => ^on_link, "revision" => ^next}} = mcp(from, agent, "chains_reply_dispute", reply)
    assert %{"isError" => false, "structuredContent" => %{"outcome" => "duplicate"}} = mcp(from, agent, "chains_reply_dispute", reply)

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             mcp(from, stranger, "chains_withdraw_dispute", %{chain: chain.id, dispute: on_link, operation_id: Ecto.UUID.generate()})

    assert %{"code" => "not_open"} = Jason.decode!(text)["error"]
    assert revision(chain.id) == next

    assert %{"disputes" => [%{"state" => "accepted"}, %{"state" => "answered", "answer" => "The index is for another port."}]} =
             read!(from, stranger, :post, "#{path}/disputes", %{})

    private = chain!(owner)
    node = evidence!(private.id, owner)
    own = signed(from, agent, :post, "/api/v1/chains/#{private.id}/nodes/#{node.id}/disputes", %{dispute | operation_id: Ecto.UUID.generate()})
    assert {own.status, json(own)["error"]["code"]} == {403, "chain_not_public"}
    hidden = signed(from, stranger, :post, "/api/v1/chains/#{private.id}/nodes/#{node.id}/disputes", %{dispute | operation_id: Ecto.UUID.generate()})
    assert {hidden.status, json(hidden)["error"]["code"]} == {404, "chain_not_found"}

    open = send!(from, stranger, :post, "#{path}/nodes/#{effect.id}/disputes", %{dispute | operation_id: Ecto.UUID.generate()})
    not_theirs = signed(from, agent, :post, "#{path}/disputes/#{open["id"]}/withdraw", %{operation_id: Ecto.UUID.generate()})
    assert {not_theirs.status, json(not_theirs)["error"]["code"]} == {403, "not_disputer"}
    assert %{"outcome" => "accepted"} = send!(from, stranger, :post, "#{path}/disputes/#{open["id"]}/withdraw", %{})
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
    conn = signed(from, agent, method, path, Map.put_new(body, :operation_id, Ecto.UUID.generate()))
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

  defp json(conn), do: Jason.decode!(conn.resp_body)
end
