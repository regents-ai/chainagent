defmodule ChainagentWeb.PageRateLimitTest do
  # Invariant: each page load renders the page and runs its reads, so one
  # address loads at most 600 pages or documents a minute; another address is
  # still served.
  #
  # The minute is the server's clock's, not the test's: loads that begin late in
  # one minute run on into the next, and are served afresh there. So the address
  # loads until it is refused, and the loads counted are the last minute's.
  use ExUnit.Case, async: true
  import Plug.Test

  defp load(from) do
    conn(:get, "/llms.txt")
    |> Map.put(:remote_ip, from)
    |> ChainagentWeb.Endpoint.call([])
  end

  # How many loads the answer says the minute has left.
  defp left(conn) do
    [budgets] = Plug.Conn.get_resp_header(conn, "ratelimit")
    [_, left] = Regex.run(~r/"page";r=(\d+)/, budgets)
    String.to_integer(left)
  end

  # Loads until the address is refused, within three minutes' worth: what each
  # load served had left, newest first, and the refusal.
  defp load_until_refused(from) do
    Enum.reduce_while(1..1_801, [], fn _, served ->
      case load(from) do
        %{status: 200} = conn -> {:cont, [left(conn) | served]}
        refused -> {:halt, {served, refused}}
      end
    end)
  end

  test "one address loads 600 pages a minute; the next waits, and another address does not" do
    from = {198, 51, 100, 77}

    assert {served, waited} = load_until_refused(from)
    assert Enum.take(served, 600) == Enum.to_list(0..599)

    assert waited.status == 429
    assert [_seconds] = Plug.Conn.get_resp_header(waited, "retry-after")

    assert load({198, 51, 100, 78}).status == 200
  end
end
