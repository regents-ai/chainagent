defmodule ChainagentWeb.CanonicalHostTest do
  # Regression: opening the Fly default address (https://chainagent-ai.fly.dev)
  # rendered HTML on the wrong host, so LiveView's WebSocket upgrade failed
  # Phoenix's origin check and logged an error in production.
  use ExUnit.Case, async: true

  import Plug.Conn, only: [get_resp_header: 2]
  import Plug.Test, only: [conn: 2]

  alias ChainagentWeb.Endpoint
  alias ChainagentWeb.Plugs.CanonicalHost

  test "redirects the Fly .fly.dev hostname to the canonical address with path and query" do
    response = request(:get, "/board?sort=newest", "chainagent-ai.fly.dev")

    assert response.status == 301
    assert get_resp_header(response, "location") == [Endpoint.url() <> "/board?sort=newest"]
  end

  test "redirects the www. alias to the canonical address" do
    response = request(:get, "/inventory", "www." <> Endpoint.host())

    assert response.status == 301
    assert get_resp_header(response, "location") == [Endpoint.url() <> "/inventory"]
  end

  test "preserves method with 308 for non-GET requests on an alternate host" do
    response = request(:post, "/api/v1/takes", "chainagent-ai.fly.dev")

    assert response.status == 308
    assert get_resp_header(response, "location") == [Endpoint.url() <> "/api/v1/takes"]
  end

  test "passes the canonical host and local health-check hosts through" do
    response = request(:get, "/llms.txt", "localhost")
    assert response.status == 200

    health_conn = %{conn(:get, "/healthz") | host: "localhost"} |> CanonicalHost.call([])
    refute health_conn.halted

    assert CanonicalHost.redirect_host?("chainagent.ai", "chainagent.ai") == false
    assert CanonicalHost.redirect_host?("localhost", "chainagent.ai") == false
    assert CanonicalHost.redirect_host?("127.0.0.1", "chainagent.ai") == false
  end

  test "never loops when the canonical host itself is on .fly.dev" do
    assert CanonicalHost.redirect_host?(
             "chainagent-staging.fly.dev",
             "chainagent-staging.fly.dev"
           ) == false

    assert CanonicalHost.redirect_host?(
             "www.chainagent-staging.fly.dev",
             "chainagent-staging.fly.dev"
           ) == true
  end

  test "matches hostnames case-insensitively" do
    assert CanonicalHost.redirect_host?("Chainagent-AI.FLY.DEV", "chainagent.ai") == true
    assert CanonicalHost.redirect_host?("WWW.CHAINAGENT.AI", "chainagent.ai") == true
    assert CanonicalHost.redirect_host?("CHAINAGENT.AI", "chainagent.ai") == false
  end

  defp request(method, path, host) do
    %{conn(method, path) | host: host}
    |> Endpoint.call(Endpoint.init([]))
  end
end
