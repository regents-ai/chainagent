defmodule ChainagentWeb.SharePictureTest do
  # Regression: shared links showed mark.png, a 1024 x 512 crown, by a plain
  # path, so X kept its first copy of the picture for good. The picture is now
  # named by its digested address, and the size the page gives is the picture's
  # own. A release reads the digested names from the manifest into the
  # endpoint's static cache; this puts the same entry there, so it shares the
  # endpoint's cache with every other test and runs alone.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest

  @endpoint ChainagentWeb.Endpoint
  @picture "/images/og-image.jpg"
  @digested "/images/og-image-0123456789abcdef.jpg?vsn=d"
  @clean_digested "/images/og-image-0123456789abcdef.jpg"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo)

    Phoenix.Config.cache(@endpoint, {:__phoenix_static__, @picture}, fn _ ->
      {:cache, {@digested, nil}}
    end)

    on_exit(fn ->
      Phoenix.Config.clear_cache(@endpoint)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)
  end

  test "shared links name the fast JPEG picture cleanly, plus square OG, Farcaster 3:2, and precomposed touch icon" do
    html = build_conn() |> get("/") |> html_response(200)
    url = @endpoint.url() <> @clean_digested

    assert html =~ ~s(<meta property="og:image" content="#{url}">)
    assert html =~ ~s(<meta name="twitter:image" content="#{url}">)
    assert html =~ ~s(<meta property="og:image:type" content="image/jpeg">)
    assert html =~ ~s(<meta property="og:title" content="Chainagent — Signals to Action.">)
    assert html =~ ~s(<title data-prefix="">Chainagent</title>)
    assert html =~ ~s(property="og:image:width" content="600")
    assert html =~ ~s(name="fc:miniapp")
    assert html =~ ~s(name="fc:frame")

    jpg = File.read!(Path.join(:code.priv_dir(:chainagent), "static" <> @picture))
    assert <<0xFF, 0xD8, 0xFF, _rest::binary>> = jpg
    assert byte_size(jpg) < 150_000

    assert html =~ ~s(<meta property="og:image:width" content="1200">)
    assert html =~ ~s(<meta property="og:image:height" content="630">)
    assert html =~ ~s(<meta property="og:image:alt" content="Chainagent: Signals to Action.)
    assert html =~ ~s(<meta name="twitter:image:alt" content="Chainagent: Signals to Action.)
    refute html =~ "built from sources"
  end
end
