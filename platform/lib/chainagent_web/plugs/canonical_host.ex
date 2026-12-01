defmodule ChainagentWeb.Plugs.CanonicalHost do
  @moduledoc """
  The site lives at one address. Visits to its `www.` name or Fly's `.fly.dev`
  host are sent to the same page on the canonical address, because a page opened
  on another host cannot connect its LiveView socket back to the server: Phoenix
  refuses the socket origin and every reading, wallet and account stays unloaded.
  """

  @behaviour Plug

  import Plug.Conn

  alias ChainagentWeb.Endpoint

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{host: host} = conn, _opts) do
    if redirect_host?(host, Endpoint.host()) do
      location = Endpoint.url() <> conn.request_path <> query_suffix(conn.query_string)

      status =
        if conn.method in ["GET", "HEAD"], do: :moved_permanently, else: :permanent_redirect

      conn |> put_resp_header("location", location) |> send_resp(status, "") |> halt()
    else
      conn
    end
  end

  @doc false
  def redirect_host?(host, canonical) when is_binary(host) and is_binary(canonical) do
    host = String.downcase(host)
    canonical = String.downcase(canonical)

    host != canonical and
      (host == "www." <> canonical or
         (String.ends_with?(host, ".fly.dev") and host != ".fly.dev"))
  end

  def redirect_host?(_host, _canonical), do: false

  defp query_suffix(""), do: ""
  defp query_suffix(query), do: "?" <> query
end
