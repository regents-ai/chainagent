defmodule Chainagent.Research.TakeScaffoldTest do
  use ExUnit.Case, async: true

  alias Chainagent.Research.TakeScaffold

  test "scaffolds the cryptography breaking example with blockchain tokens down and cybersecurity tokens up" do
    take =
      "Rumors of cryptography breaking cause worry for blockchains because it loses security, so those tokens go down while cybersecurity tokens go up."

    scaffold = take |> TakeScaffold.build() |> TakeScaffold.apply_exclusions()

    assert scaffold.category == "security"
    assert length(scaffold.steps) >= 3

    down_symbols = Enum.map(scaffold.tokens_down, & &1.symbol)
    up_symbols = Enum.map(scaffold.tokens_up, & &1.symbol)

    assert "BTC" in down_symbols
    assert "ETH" in down_symbols
    assert "PLTR" in up_symbols
    assert "MSFTc" in up_symbols
    assert scaffold.predictions != []
    assert scaffold.feeds != []
  end

  test "scaffolds arbitrary custom plain-English Takes with directly named tickers" do
    take = "A major outage hurts Amazon fulfillment while Palantir defense contracts rise."

    scaffold = take |> TakeScaffold.build() |> TakeScaffold.apply_exclusions()

    down_symbols = Enum.map(scaffold.tokens_down, & &1.symbol)
    up_symbols = Enum.map(scaffold.tokens_up, & &1.symbol)

    assert "AMZNc" in down_symbols
    assert "PLTR" in up_symbols
    assert length(scaffold.steps) >= 2
    assert scaffold.predictions != []
    assert scaffold.feeds != []
  end

  test "toggling a step off updates active step count and marks dependent items inactive" do
    scaffold = TakeScaffold.default()
    full = TakeScaffold.apply_exclusions(scaffold)
    muted = TakeScaffold.apply_exclusions(scaffold, MapSet.new(["s3"]))

    assert muted.active_steps == full.active_steps - 1
    assert muted.conviction < full.conviction
    assert Enum.any?(muted.tokens_down, &(not &1.active?))
  end

  test "supply and drought chains map to macro/commodity tokens and never irrelevant crypto feeds" do
    scaffold =
      "The drought raised grain prices."
      |> TakeScaffold.build()
      |> TakeScaffold.apply_exclusions()

    up_symbols = Enum.map(scaffold.tokens_up, & &1.symbol)
    feed_keys = Enum.map(scaffold.feeds, & &1.key)

    assert "USO" in up_symbols or "SLV" in up_symbols
    refute "ethereum_blog" in feed_keys
  end

  test "to_json exposes structured chain, affected predictions, up/down tokens, and feeds" do
    json = TakeScaffold.default() |> TakeScaffold.to_json()

    assert is_binary(json.chain.title)
    assert is_list(json.chain.steps)
    assert is_list(json.affected_predictions)
    assert is_list(json.affected_tokens.down)
    assert is_list(json.affected_tokens.up)
    assert is_list(json.watching_feeds)
  end
end
