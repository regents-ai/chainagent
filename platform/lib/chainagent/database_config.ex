defmodule Chainagent.DatabaseConfig do
  @moduledoc false

  @cluster_id "kzpwm0j91dgr4nv3"
  @legacy_cluster_id "dzx6qo6xqzvojpv5"
  @cluster_ids [@cluster_id, @legacy_cluster_id]
  @cluster_name "regents-platform-prod"
  @production_database_hosts [
    "direct.#{@cluster_id}.flympg.net",
    "direct.#{@legacy_cluster_id}.flympg.net"
  ]
  # Superseded identities refused in production configuration: the legacy
  # platform application and the retired rehearsal cluster.
  @production_identities ["platform-phx", "regents-pg-test", "nvwq9ozp9ye03kl1"]
  @staging_hosts ["regents-staging-db.flycast", "regents-staging-db.internal"]
  # Staging can never reach production, so it refuses production's cluster, database
  # host and web applications anywhere in a URL (host, database or credentials). These
  # terms are staging's alone: production runs on the shared database, so refusing
  # production app names on the production role would refuse release commands.
  @staging_refusals [
    @cluster_id,
    @legacy_cluster_id,
    "chainagent-ai",
    "regents-sh-web"
    | @production_database_hosts ++ @production_identities
  ]
  @deployment_role_error ~s(CHAINAGENT_DEPLOYMENT_ROLE must be set to "production" or "staging")
  @remote_target_error "remote database access requires cluster #{@cluster_id} named #{@cluster_name}"
  # Serving, development and tests each hold 5 connections: the database queues
  # (`default` and `points`, config/config.exs) take 3 at most, which leaves 2 for
  # pages in development as in production.
  @pool_size 5

  def runtime_config!(environment, getenv \\ &System.get_env/1)

  def runtime_config!(:prod, getenv) do
    role = deployment_role!(getenv)
    getenv |> database_url!("DATABASE_POOLED_URL", role) |> serving()
  end

  def runtime_config!(:dev, getenv) do
    case remote_target(getenv) do
      :local ->
        partition = getenv.("CHAINAGENT_DEV_PARTITION") || ""

        unless Regex.match?(~r/\A[a-z0-9_]*\z/, partition),
          do: raise("invalid development partition")

        [
          username: getenv.("USER"),
          password: nil,
          hostname: "127.0.0.1",
          port: 5432,
          database: "chainagent#{partition}_dev",
          pool_size: @pool_size
        ]

      :remote ->
        getenv
        |> database_url!("DATABASE_POOLED_URL", :remote)
        |> Keyword.put(:pool_size, @pool_size)
    end
  end

  def runtime_config!(:test, getenv) do
    partition = getenv.("MIX_TEST_PARTITION") || ""
    unless Regex.match?(~r/\A[a-z0-9_]*\z/, partition), do: raise("invalid test partition")

    [
      username: getenv.("USER"),
      password: nil,
      hostname: "127.0.0.1",
      port: 5432,
      database: "chainagent#{partition}_test",
      pool: Ecto.Adapters.SQL.Sandbox,
      pool_size: @pool_size
    ]
  end

  @doc "Whether a developer's machine is set to use the remote database instead of its own."
  def remote?(getenv \\ &System.get_env/1), do: remote_target(getenv) == :remote

  @doc """
  The one connection the site's listeners share (`Chainagent.SharedChanges`): the
  serving login and address, outside the pool.
  """
  def notifications_config!(environment, getenv \\ &System.get_env/1) do
    environment
    |> runtime_config!(getenv)
    |> Keyword.drop([:pool, :pool_size, :max_lifetime, :parameters])
    |> connection_keys()
    |> Keyword.merge(auto_reconnect: true, parameters: [application_name: "chainagent-listen"])
  end

  # Postgrex.Notifications takes connection keys, not the repository's URL.
  defp connection_keys(options) do
    case Keyword.pop(options, :url) do
      {nil, options} -> options
      {url, options} -> Keyword.merge(Ecto.Repo.Supervisor.parse_url(url), options)
    end
  end

  def release_config!(getenv \\ &System.get_env/1) do
    role = deployment_role!(getenv)
    if role == :production, do: require_production_target!(getenv)
    database_url!(getenv, "DATABASE_DIRECT_URL", role)
  end

  # The serving connection shares one database with every other site, so it holds
  # five connections, names itself in pg_stat_activity, keeps connection details out
  # of its errors, and gives up on a statement, a lock wait or an idle open
  # transaction before it can stall anyone else. Each connection is replaced after
  # nine to ten minutes, spread so the pool never reconnects at once: when Fly's
  # proxy in front of the database restarts, it closes any connection still open ten
  # minutes later, and Fly's guide for Ecto recycles on this schedule to stay ahead
  # of it. Release commands connect with their own login and none of these limits.
  defp serving(options) do
    Keyword.merge(options,
      pool_size: @pool_size,
      max_lifetime: 540_000..600_000,
      show_sensitive_data_on_connection_error: false,
      parameters: [
        application_name: "chainagent-web",
        statement_timeout: "15000",
        lock_timeout: "5000",
        idle_in_transaction_session_timeout: "15000"
      ]
    )
  end

  # No default and no fallback between roles: an unset or unrecognized role stops
  # the boot before any database URL is read.
  defp deployment_role!(getenv) do
    case getenv.("CHAINAGENT_DEPLOYMENT_ROLE") do
      "production" -> :production
      "staging" -> :staging
      _unset_or_unknown -> raise @deployment_role_error
    end
  end

  # The hosts a venue admits (any, for a developer's remote target) and the terms
  # its URL may not name anywhere. Production serves and runs its release commands
  # on the database's direct address.
  defp venue(:production), do: {@production_database_hosts, @production_identities}
  defp venue(:staging), do: {@staging_hosts, @staging_refusals}
  defp venue(:remote), do: {nil, @production_identities}

  defp database_url!(getenv, variable, venue) do
    {admitted_hosts, refused_terms} = venue(venue)

    with value when is_binary(value) and value != "" <- getenv.(variable),
         {:ok, %URI{scheme: scheme, host: host, path: "/" <> database, userinfo: userinfo} = uri}
         when scheme in ["postgres", "postgresql"] <- URI.new(value),
         true <- present?(host) and present?(database) and valid_userinfo?(userinfo),
         false <- refused_identity?(uri, refused_terms),
         true <- fixed_endpoint?(uri),
         normalized_uri = normalize_fly_mpg(uri),
         {:ok, url, admitted_host} <- admit(normalized_uri, admitted_hosts),
         true <- valid_ecto_url?(url) do
      connection_options(url, admitted_host)
    else
      value when value in [nil, ""] -> raise "#{variable} is required"
      _ -> raise "#{variable} must be a valid PostgreSQL URL for the approved target"
    end
  end

  # Fly Managed Postgres (`fly mpg attach`) writes a `pgbouncer.<id>.flympg.net`
  # URL with `?sslmode=require`. PgBouncer rejects startup parameters
  # (`statement_timeout`, `lock_timeout`, `idle_in_transaction_session_timeout`)
  # and does not support LISTEN/NOTIFY. Rewrite to `direct.<id>.flympg.net` and
  # strip verified TLS-only query params so explicit `verify_peer` TLS governs.
  defp normalize_fly_mpg(%URI{host: host} = uri) do
    lower_host = String.downcase(host)

    if fly_mpg_host?(lower_host) do
      upgraded_host =
        if String.starts_with?(lower_host, "pgbouncer."),
          do: String.replace_prefix(lower_host, "pgbouncer.", "direct."),
          else: lower_host

      %{uri | host: upgraded_host, query: nil}
    else
      uri
    end
  end

  defp admit(%URI{host: host} = uri, nil), do: {:ok, URI.to_string(uri), host}

  defp admit(%URI{host: host} = uri, admitted_hosts) do
    admitted_host = String.downcase(host)

    if admitted_host in admitted_hosts,
      do: {:ok, URI.to_string(%{uri | host: admitted_host}), admitted_host},
      else: :error
  end

  defp valid_ecto_url?(value) do
    Ecto.Repo.Supervisor.parse_url(value)
    true
  rescue
    _error -> false
  end

  # Every host an allowlist admits is fixed by its hostname alone, so none may carry
  # a port other than PostgreSQL's or unsafe query options: Ecto turns every URL
  # query key into an atom and merges parsed URL options after the explicit Repo
  # configuration, so even encoded or future aliases could otherwise weaken TLS or
  # replace the endpoint after this module's checks. Fly MPG attach URLs may carry
  # only `sslmode=require` or `sslmode=verify-full`, which `normalize_fly_mpg/1`
  # strips in favour of explicit `verify_peer` TLS options.
  defp fixed_endpoint?(%URI{host: host, port: port, query: query}) do
    cond do
      fly_mpg_host?(host) ->
        port in [nil, 5432] and safe_fly_mpg_query?(query)

      String.downcase(host) in @staging_hosts ->
        port in [nil, 5432] and query in [nil, ""]

      true ->
        true
    end
  end

  defp safe_fly_mpg_query?(query) when query in [nil, ""], do: true

  defp safe_fly_mpg_query?(query) when query in ["sslmode=require", "sslmode=verify-full"],
    do: true

  defp safe_fly_mpg_query?(_query), do: false

  # A URL without a port connects to PostgreSQL's, not the disabled placeholder
  # port in config.exs, which an explicit option would otherwise keep.
  defp connection_options(url, host) do
    options = [url: url, port: URI.parse(url).port || 5432, socket_options: [:inet6]]
    if fly_mpg_host?(host), do: fly_mpg_options(host) ++ options, else: options
  end

  # The direct address presents a public certificate for its own name.
  defp fly_mpg_options(host) do
    [
      ssl: [
        verify: :verify_peer,
        # Read before the application loads castore into `cacerts_get/0`.
        cacertfile: CAStore.file_path(),
        server_name_indication: String.to_charlist(host),
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
      ]
    ]
  end

  defp fly_mpg_host?(host) do
    host = String.downcase(host)
    host != "flympg.net" and String.ends_with?(host, ".flympg.net")
  end

  defp remote_target(getenv) do
    cluster_id = getenv.("CHAINAGENT_DATABASE_CLUSTER_ID")
    cluster_name = getenv.("CHAINAGENT_DATABASE_CLUSTER_NAME")

    cond do
      production_identity?(getenv.("FLY_APP_NAME")) -> raise @remote_target_error
      is_nil(cluster_id) and is_nil(cluster_name) -> :local
      cluster_id in @cluster_ids and cluster_name == @cluster_name -> :remote
      true -> raise @remote_target_error
    end
  end

  defp require_production_target!(getenv) do
    if getenv.("CHAINAGENT_DATABASE_TARGET_MODE") == "production" and
         getenv.("CHAINAGENT_DATABASE_CLUSTER_ID") in @cluster_ids and
         getenv.("CHAINAGENT_DATABASE_CLUSTER_NAME") == @cluster_name and
         not production_identity?(getenv.("FLY_APP_NAME")) do
      :ok
    else
      raise "database migration requires production mode for cluster #{@cluster_id} named #{@cluster_name}"
    end
  end

  defp valid_userinfo?(userinfo) when is_binary(userinfo),
    do: userinfo |> String.split(":", parts: 2) |> Enum.map(&present?/1) == [true, true]

  defp valid_userinfo?(_userinfo), do: false

  defp refused_identity?(%URI{} = uri, refused_terms) do
    Enum.any?([uri.host, uri.path, uri.userinfo], &names_any?(&1, refused_terms))
  end

  defp production_identity?(value), do: names_any?(value, @production_identities)

  defp names_any?(value, terms) when is_binary(value) do
    decoded = value |> URI.decode() |> String.downcase()
    Enum.any?(terms, &String.contains?(decoded, &1))
  end

  defp names_any?(_value, _terms), do: false

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
