defmodule Chainagent.DatabaseConfigTest do
  use ExUnit.Case, async: true

  alias Chainagent.DatabaseConfig

  @serving "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net/regents_prod"
  @env %{"CHAINAGENT_DEPLOYMENT_ROLE" => "production", "DATABASE_POOLED_URL" => @serving}

  defp getenv(name), do: Map.get(@env, name)

  test "production serves and listens on the direct address with the same login" do
    serving = DatabaseConfig.runtime_config!(:prod, &getenv/1)
    listening = DatabaseConfig.notifications_config!(:prod, &getenv/1)

    assert serving[:url] == @serving
    assert serving[:pool_size] == 5
    assert serving[:max_lifetime] == 540_000..600_000
    assert serving[:ssl][:verify] == :verify_peer
    assert serving[:ssl][:server_name_indication] == ~c"direct.kzpwm0j91dgr4nv3.flympg.net"

    assert serving[:parameters] == [
             application_name: "chainagent-web",
             statement_timeout: "15000",
             lock_timeout: "5000",
             idle_in_transaction_session_timeout: "15000"
           ]

    # Postgrex.Notifications reads connection keys, never a URL.
    refute Keyword.has_key?(listening, :url)
    assert listening[:hostname] == "direct.kzpwm0j91dgr4nv3.flympg.net"
    assert listening[:database] == "regents_prod"
    assert listening[:username] == "serving"
    assert listening[:password] == "secret"
    assert listening[:port] == 5432
    assert listening[:ssl][:verify] == :verify_peer
    assert listening[:ssl][:server_name_indication] == ~c"direct.kzpwm0j91dgr4nv3.flympg.net"
    assert listening[:auto_reconnect]
    assert listening[:parameters] == [application_name: "chainagent-listen"]

    for pool_only <- [:pool_size, :max_lifetime],
        do: refute(Keyword.has_key?(listening, pool_only))
  end

  test "production rewrites Fly MPG attach pgbouncer URLs with sslmode=require to direct" do
    attached =
      "postgres://serving:secret@pgbouncer.kzpwm0j91dgr4nv3.flympg.net:5432/regents_prod?sslmode=require"

    env = %{
      "CHAINAGENT_DEPLOYMENT_ROLE" => "production",
      "CHAINAGENT_DATABASE_TARGET_MODE" => "production",
      "CHAINAGENT_DATABASE_CLUSTER_ID" => "kzpwm0j91dgr4nv3",
      "CHAINAGENT_DATABASE_CLUSTER_NAME" => "regents-platform-prod",
      "DATABASE_POOLED_URL" => attached,
      "DATABASE_DIRECT_URL" => attached
    }

    serving = DatabaseConfig.runtime_config!(:prod, &Map.get(env, &1))
    release = DatabaseConfig.release_config!(&Map.get(env, &1))

    assert serving[:url] ==
             "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net:5432/regents_prod"

    assert serving[:ssl][:verify] == :verify_peer
    assert serving[:ssl][:server_name_indication] == ~c"direct.kzpwm0j91dgr4nv3.flympg.net"
    assert release[:url] == serving[:url]
  end

  test "production also accepts legacy cluster id dzx6qo6xqzvojpv5" do
    legacy = "postgres://serving:secret@direct.dzx6qo6xqzvojpv5.flympg.net/regents_prod"

    env = %{
      "CHAINAGENT_DEPLOYMENT_ROLE" => "production",
      "CHAINAGENT_DATABASE_TARGET_MODE" => "production",
      "CHAINAGENT_DATABASE_CLUSTER_ID" => "dzx6qo6xqzvojpv5",
      "CHAINAGENT_DATABASE_CLUSTER_NAME" => "regents-platform-prod",
      "DATABASE_POOLED_URL" => legacy,
      "DATABASE_DIRECT_URL" => legacy
    }

    assert DatabaseConfig.runtime_config!(:prod, &Map.get(env, &1))[:url] == legacy
    assert DatabaseConfig.release_config!(&Map.get(env, &1))[:url] == legacy
  end

  test "production admits approved addresses alone, for serving and for release commands" do
    release_target = %{
      "CHAINAGENT_DEPLOYMENT_ROLE" => "production",
      "CHAINAGENT_DATABASE_TARGET_MODE" => "production",
      "CHAINAGENT_DATABASE_CLUSTER_ID" => "kzpwm0j91dgr4nv3",
      "CHAINAGENT_DATABASE_CLUSTER_NAME" => "regents-platform-prod"
    }

    for url <- [
          "postgres://serving:secret@other.flympg.net/regents_prod",
          "postgres://serving:secret@pgbouncer.other.flympg.net/regents_prod?sslmode=require",
          "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net:6543/regents_prod",
          "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net/regents_prod?ssl=false",
          "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net/regents_prod?sslmode=disable",
          "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net/regents_prod?sslmode=require&ssl=false",
          "postgres://serving:secret@direct.kzpwm0j91dgr4nv3.flympg.net./regents_prod"
        ] do
      serving = Map.put(release_target, "DATABASE_POOLED_URL", url)
      release = Map.put(release_target, "DATABASE_DIRECT_URL", url)

      assert_raise RuntimeError, ~r/approved target/, fn ->
        DatabaseConfig.runtime_config!(:prod, &Map.get(serving, &1))
      end

      assert_raise RuntimeError, ~r/approved target/, fn ->
        DatabaseConfig.release_config!(&Map.get(release, &1))
      end
    end
  end
end
