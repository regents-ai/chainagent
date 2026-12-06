defmodule Chainagent.SiteUrl do
  @moduledoc """
  Resolves the site's public base URL from application configuration without
  coupling domain modules directly to `ChainagentWeb.Endpoint`.
  """

  @doc "The configured public origin (`scheme://host[:port]`) with no trailing slash."
  @spec base() :: String.t()
  def base do
    endpoint_cfg = Application.get_env(:chainagent, ChainagentWeb.Endpoint, [])
    url_cfg = Keyword.get(endpoint_cfg, :url, [])
    http_cfg = Keyword.get(endpoint_cfg, :http, [])

    scheme = Keyword.get(url_cfg, :scheme) || "http"
    host = Keyword.get(url_cfg, :host) || "localhost"
    port = Keyword.get(url_cfg, :port) || Keyword.get(http_cfg, :port)

    port_suffix =
      case {scheme, port} do
        {"http", 80} -> ""
        {"https", 443} -> ""
        {_s, nil} -> ""
        {_s, p} -> ":#{p}"
      end

    "#{scheme}://#{host}#{port_suffix}"
  end
end
