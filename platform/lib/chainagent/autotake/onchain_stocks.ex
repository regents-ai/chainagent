defmodule Chainagent.Autotake.OnchainStocks do
  @moduledoc """
  Autolaunch onchain tokenized stock catalog and read-only market adapters for
  Base (8453, Coinbase `*c` equities) and Robinhood Chain (4663).

  Mirrors `Regents.Autolaunch.Stocks` token addresses, Chainlink 8-decimal
  `latestRoundData()` feeds, and GeckoTerminal pool OHLCV endpoints so Autotake
  paper strategies can simulate onchain equities alongside Coinbase crypto pairs.
  """

  @geckoterminal_api "https://api.geckoterminal.com/api/v2"
  @latest_round_data_selector "0xfeaf968c"
  @chainlink_decimals 8
  @chainlink_max_age_seconds 7 * 24 * 60 * 60
  @autolaunch_url "https://regents.sh/autolaunch/stocks"

  @base_usdc "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913"
  @robinhood_usdg "0x5fc5360d0400a0fd4f2af552add042d716f1d168"

  @type stock :: %{
          id: String.t(),
          pair: String.t(),
          symbol: String.t(),
          ticker: String.t(),
          name: String.t(),
          chain: String.t(),
          chain_id: pos_integer(),
          issuer: String.t(),
          decimals: pos_integer(),
          quote: String.t(),
          quote_address: String.t(),
          token_address: String.t(),
          feed_address: String.t(),
          pool_address: String.t(),
          venue: String.t(),
          gecko_network: String.t(),
          baseline_price: float(),
          autolaunch_url: String.t()
        }

  @catalog [
    # Base (8453) — Coinbase tokenized equities (*c, 8 decimals, USDC pools)
    %{
      id: "base-nvdac",
      pair: "NVDAc-USD",
      symbol: "NVDAc",
      ticker: "NVDA",
      name: "NVIDIA Corporation",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb20000000000000000000078ee7ce2fE4908108C",
      feed_address: "0x04689a41629776563E6822F76f2e57D148d28513",
      pool_address: "0x853f5f1b92b16714fe6cda67caad0856b83c7ab9",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 142.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-aaplc",
      pair: "AAPLc-USD",
      symbol: "AAPLc",
      ticker: "AAPL",
      name: "Apple Inc.",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb200000000000000000000C2e324d24d7eEcd1fb",
      feed_address: "0x787f13dEa48Db0897CbCDD985de77809D837F988",
      pool_address: "0xa3b1e3f9747065e2073722ff4c9027d3ea4994f0",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 232.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-amznc",
      pair: "AMZNc-USD",
      symbol: "AMZNc",
      ticker: "AMZN",
      name: "Amazon.com, Inc.",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb200000000000000000000d9192b6B456483C2E8",
      feed_address: "0x06A8E4b3aBB3B7543d8396FB2B763d22820cB295",
      pool_address: "0xd03bc8c7f2faedce2aac81bf0444aea08ea06e9b",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 208.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-googlc",
      pair: "GOOGLc-USD",
      symbol: "GOOGLc",
      ticker: "GOOGL",
      name: "Alphabet Inc. (Class A)",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb2000000000000000000002D0BA3164cc74f58B7",
      feed_address: "0x5bF49E0ffA937CE2FfF033c739aD7C634c4D34F2",
      pool_address: "0xb1987cad1682841b4b641d50e520777ec5ab5542",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 178.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-metac",
      pair: "METAc-USD",
      symbol: "METAc",
      ticker: "META",
      name: "Meta Platforms, Inc.",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb2000000000000000000008bC8786B856E61707C",
      feed_address: "0x6526aE6797A76123638b863AeE4dD27Ba4E4b27D",
      pool_address: "0xeaf57753bc382e0324a1d43f72e7027705a2273e",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 592.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-msftc",
      pair: "MSFTc-USD",
      symbol: "MSFTc",
      ticker: "MSFT",
      name: "Microsoft Corporation",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xB200000000000000000000Ab99cFa739E253872B",
      feed_address: "0xeB10A6c9aa7E537aEd766C08c35Dae35B321b18c",
      pool_address: "0x7103eb3c9590d1281f7dc03b2a9ee27c39df5d54",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 428.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-mstrc",
      pair: "MSTRc-USD",
      symbol: "MSTRc",
      ticker: "MSTR",
      name: "Strategy Inc.",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb2000000000000000000004884b426556b92883d",
      feed_address: "0xB3cE282CD188b35DA0E38D8Bc7d58e33173D202a",
      pool_address: "0x8b27f626ab668197000bc722a1012022caed10e2",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 340.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-sndkc",
      pair: "SNDKc-USD",
      symbol: "SNDKc",
      ticker: "SNDK",
      name: "Sandisk Corporation",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb200000000000000000000397293Cb8cda9a10c5",
      feed_address: "0x388b0dC46C0Fb05A74BeE0994fa5b02c6Fcca2eA",
      pool_address: "0x5a8236f575471e7bfca2c8462a200c28f737246e",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 54.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-spcxc",
      pair: "SPCXc-USD",
      symbol: "SPCXc",
      ticker: "SPCX",
      name: "SpaceX (Space Exploration Technologies)",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb2000000000000000000007b9fcbd005511aCBd5",
      feed_address: "0x6A634B235903C4ad6376892180d6fF8612e3Fa68",
      pool_address: "0x0bf58fe0fac935ac69595c19b12ba0d75e3f8c0e",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 215.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "base-tslac",
      pair: "TSLAc-USD",
      symbol: "TSLAc",
      ticker: "TSLA",
      name: "Tesla, Inc.",
      chain: "base",
      chain_id: 8453,
      issuer: "Coinbase",
      decimals: 8,
      quote: "USDC",
      quote_address: @base_usdc,
      token_address: "0xb2000000000000000000001e800a7f5189430cD0",
      feed_address: "0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4",
      pool_address: "0x469337fdcc5e8f38e2e4b670b04f57865d13a7bb",
      venue: "Aerodrome",
      gecko_network: "base",
      baseline_price: 345.0,
      autolaunch_url: @autolaunch_url
    },
    # Robinhood Chain (4663) — Tokenized equities & ETFs (18 decimals, USDG pools)
    %{
      id: "robinhood-tsm",
      pair: "TSM-USD",
      symbol: "TSM",
      ticker: "TSM",
      name: "Taiwan Semiconductor (TSMC)",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x58FfE4a942d3885bAa22D7520691F611EF09e7AA",
      feed_address: "0x874cF94aa8eC88Fd9560094dD065f2fB3E41Fc2F",
      pool_address: "0x07e8ea83d4c1340774c8965125e26e12bf943bf1",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 196.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-spy",
      pair: "SPY-USD",
      symbol: "SPY",
      ticker: "SPY",
      name: "SPDR S&P 500 ETF Trust",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x117cc2133c37B721F49dE2A7a74833232B3B4C0C",
      feed_address: "0x319724394D3A0e3669269846abE664Cd621f9f6A",
      pool_address: "0xfe2a80bb5618fd14984b92ca6d45bf5ba67443ddb1435e28b2e48df2fc1526cd",
      venue: "Uniswap v4",
      gecko_network: "robinhood",
      baseline_price: 598.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-qqq",
      pair: "QQQ-USD",
      symbol: "QQQ",
      ticker: "QQQ",
      name: "Invesco QQQ ETF",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xD5f3879160bc7c32ebb4dC785F8a4F505888de68",
      feed_address: "0x80901d846d5D7B030F26B480776EE3b29374C2ae",
      pool_address: "0xd60a5d14db690b7afad71f76b108071d7175597d",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 512.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-sgov",
      pair: "SGOV-USD",
      symbol: "SGOV",
      ticker: "SGOV",
      name: "iShares 0-3 Month Treasury Bond ETF",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x92FD66527192E3e61d4DDd13322Aa222DE86F9B5",
      feed_address: "0xa0DF4ee0fFf975306345875E3548Fcc519577A11",
      pool_address: "0xfab520051f96f4d2a32c22b6a3dd7fffdf231bfe",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 100.4,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-amd",
      pair: "AMD-USD",
      symbol: "AMD",
      ticker: "AMD",
      name: "Advanced Micro Devices, Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x86923f96303D656E4aa86D9d42D1e57ad2023fdC",
      feed_address: "0x943A29E7ae51A4798823ca9eEd2ed533B2A22C72",
      pool_address: "0x48d284a2a4d3dc1b3da08231fe44317e7e7aa51f",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 158.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-pltr",
      pair: "PLTR-USD",
      symbol: "PLTR",
      ticker: "PLTR",
      name: "Palantir Technologies Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x894E1EC2D74FFE5AEF8Dc8A9e84686acCB964F2A",
      feed_address: "0x820ABedFF239034956B7A9d2F0a331f9F075eB4c",
      pool_address: "0x851680416a4f4e1c463d45171d61acddbc8554c0",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 64.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-crcl",
      pair: "CRCL-USD",
      symbol: "CRCL",
      ticker: "CRCL",
      name: "Circle Internet Group, Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xdF0992E440dD0be65BD8439b609d6D4366bf1CB5",
      feed_address: "0x6652eDf64bA3731C4F2D3ce821A0Fb1f1f6b482a",
      pool_address: "0x654e4143e82a5824445ade0824351c2a9acd95a8",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 82.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-mu",
      pair: "MU-USD",
      symbol: "MU",
      ticker: "MU",
      name: "Micron Technology, Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xfF080c8ce2E5feadaCa0Da81314Ae59D232d4afD",
      feed_address: "0x425EEFdCf05ed6526C3cE61Af99429A228a6d596",
      pool_address: "0xd057b1bc54917855bbee58ead58647f47cab35e5",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 106.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-intc",
      pair: "INTC-USD",
      symbol: "INTC",
      ticker: "INTC",
      name: "Intel Corporation",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xc72b96e0E48ecd4DC75E1e45396e26300BC39681",
      feed_address: "0x3f390C5C24628Ac7C489515402235FeAD71D1913",
      pool_address: "0x2e5a92f5013a64661a49312111be2e8abd33f56a",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 24.5,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-dell",
      pair: "DELL-USD",
      symbol: "DELL",
      ticker: "DELL",
      name: "Dell Technologies Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x941AE714EC6D8130c7B75d67160Ca08f1e7d11Dd",
      feed_address: "0x1C6c8cADBe02E19129c39dDB92281cE4c0bf206b",
      pool_address: "0xc30c89cb7815a1488b7998d15eec73961707fc5a",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 128.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-slv",
      pair: "SLV-USD",
      symbol: "SLV",
      ticker: "SLV",
      name: "iShares Silver Trust",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x411eFb0E7f985935DAec3D4C3ebaEa0d0AD7D89f",
      feed_address: "0x209b73908e92Ae021826eD79609845451Ecba2ce",
      pool_address: "0x8cb787e6c315d464775289bad00fdd67d53ecb3d",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 29.5,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-uso",
      pair: "USO-USD",
      symbol: "USO",
      ticker: "USO",
      name: "United States Oil Fund",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xa30FA36Db767ad9eD3f7a60fC79526fB4d56D344",
      feed_address: "0x75a9c76Ef439e2C7c2E5a34Ab105EcFe3766431c",
      pool_address: "0x02175608f1b5e6b5ed221ccfdc7be197d111d915",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 74.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-baba",
      pair: "BABA-USD",
      symbol: "BABA",
      ticker: "BABA",
      name: "Alibaba Group Holding Limited",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xad25Ac6C84D497db898fa1E8387bf6Af3532a1c4",
      feed_address: "0x62Cc8F9b5f56a33c9C8A60c8B92779f523c4E984",
      pool_address: "0xa57ab582b310dd6f9e934ea1eeea152741545e6a",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 92.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-gme",
      pair: "GME-USD",
      symbol: "GME",
      ticker: "GME",
      name: "GameStop Corp.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0x1b0E319c6A659F002271B69dB8A7df2F911c153E",
      feed_address: "0x27C71df6A64fB476468EdF256CF72c038baB5B67",
      pool_address: "0xe9713f453adb9245b19559790c96f470a18f2fdf",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 27.0,
      autolaunch_url: @autolaunch_url
    },
    %{
      id: "robinhood-usar",
      pair: "USAR-USD",
      symbol: "USAR",
      ticker: "USAR",
      name: "USA Rare Earth, Inc.",
      chain: "robinhood",
      chain_id: 4663,
      issuer: "Robinhood",
      decimals: 18,
      quote: "USDG",
      quote_address: @robinhood_usdg,
      token_address: "0xd917B029C761D264c6A312BBbcDA868658eF86a6",
      feed_address: "0xA994d3684e8400A6c8078226925779FdeE682DD9",
      pool_address: "0x04391780f519b7d3ba59c9590459d76e23d225c4",
      venue: "Uniswap v3",
      gecko_network: "robinhood",
      baseline_price: 14.5,
      autolaunch_url: @autolaunch_url
    }
  ]

  @by_symbol Map.new(@catalog, fn s -> {String.downcase(s.symbol), s} end)
  @by_ticker Map.new(@catalog, fn s -> {String.downcase(s.ticker), s} end)
  @by_address Map.new(@catalog, fn s -> {String.downcase(s.token_address), s} end)

  @doc "All Autolaunch onchain stocks supported by Autotake."
  @spec all() :: [stock()]
  def all, do: @catalog

  @doc "Public JSON-ready representation of the Autolaunch onchain stocks catalog."
  @spec list_public() :: [map()]
  def list_public do
    Enum.map(@catalog, fn stock ->
      %{
        id: stock.id,
        pair: stock.pair,
        symbol: stock.symbol,
        ticker: stock.ticker,
        name: stock.name,
        chain: stock.chain,
        chain_id: stock.chain_id,
        issuer: stock.issuer,
        decimals: stock.decimals,
        quote: stock.quote,
        quote_address: stock.quote_address,
        token_address: stock.token_address,
        feed_address: stock.feed_address,
        pool_address: stock.pool_address,
        venue: stock.venue,
        baseline_price: stock.baseline_price,
        autolaunch_url: stock.autolaunch_url
      }
    end)
  end

  @doc """
  Resolves an onchain stock by symbol (`"NVDAc"`, `"NVDAc-USD"`, `"NVDAc-USDC"`),
  underlying ticker (`"NVDA"`, `"SPY"`), or ERC-20 token address (`"0xb200..."`).
  """
  @spec lookup(String.t()) :: {:ok, stock()} | :error
  def lookup(raw) when is_binary(raw) do
    trimmed = String.trim(raw)
    lower = String.downcase(trimmed)

    case Map.fetch(@by_address, lower) do
      {:ok, stock} ->
        {:ok, stock}

      :error ->
        base = strip_quote_suffix(lower)
        Map.fetch(@by_symbol, base) |> fallback_ticker(base)
    end
  end

  def lookup(_other), do: :error

  @doc """
  Returns the canonical Autotake trading pair for a recognized onchain stock,
  preserving Base Coinbase trailing lowercase `c` (e.g. `"NVDAc-USD"`).
  """
  @spec canonical_pair(String.t()) :: {:ok, String.t()} | :error
  def canonical_pair(raw) do
    case lookup(raw) do
      {:ok, %{pair: pair}} -> {:ok, pair}
      :error -> :error
    end
  end

  @doc "Returns true when `raw` identifies a known Autolaunch onchain stock."
  @spec stock?(String.t()) :: boolean()
  def stock?(raw), do: match?({:ok, _stock}, lookup(raw))

  @doc "Baseline USD price for offline/sandbox simulation of an onchain stock."
  @spec baseline_price(String.t()) :: float() | nil
  def baseline_price(raw) do
    case lookup(raw) do
      {:ok, %{baseline_price: price}} -> price
      :error -> nil
    end
  end

  @doc """
  Fetches daily historical OHLCV bars from GeckoTerminal for an onchain stock's
  primary USDC/USDG liquidity pool, optionally refreshing the newest point from
  the stock's Chainlink `latestRoundData()` oracle when an RPC URL is configured.
  """
  @spec fetch_daily_ohlcv(String.t() | stock(), pos_integer(), keyword()) ::
          {:ok, [map()]} | :error
  def fetch_daily_ohlcv(asset_or_stock, days, opts \\ [])

  def fetch_daily_ohlcv(asset, days, opts) when is_binary(asset) do
    case lookup(asset) do
      {:ok, stock} -> fetch_daily_ohlcv(stock, days, opts)
      :error -> :error
    end
  end

  def fetch_daily_ohlcv(%{gecko_network: network, pool_address: pool} = stock, days, opts) do
    limit = min(max(days, 1), 180)
    base_url = Keyword.get(opts, :geckoterminal_api, @geckoterminal_api)
    url = "#{base_url}/networks/#{network}/pools/#{pool}/ohlcv/day?aggregate=1&limit=#{limit}"

    case Req.get(url,
           headers: [accept: "application/json"],
           redirect: false,
           connect_options: [timeout: 3_000],
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: %{"data" => %{"attributes" => %{"ohlcv_list" => list}}}}}
      when is_list(list) and list != [] ->
        bars = parse_gecko_ohlcv(list, "geckoterminal_#{stock.chain}", days)

        if bars == [] do
          :error
        else
          {:ok, maybe_attach_chainlink_spot(bars, stock, opts)}
        end

      _unavailable ->
        :error
    end
  end

  @doc """
  Reads Chainlink `latestRoundData()` (`0xfeaf968c`, 8 decimals, 7d max age)
  for a stock's price feed when a read RPC URL is configured for its chain.
  """
  @spec fetch_chainlink_spot(String.t() | stock(), keyword()) ::
          {:ok, %{price: float(), timestamp: DateTime.t(), source: String.t()}} | :error
  def fetch_chainlink_spot(asset_or_stock, opts \\ [])

  def fetch_chainlink_spot(asset, opts) when is_binary(asset) do
    case lookup(asset) do
      {:ok, stock} -> fetch_chainlink_spot(stock, opts)
      :error -> :error
    end
  end

  def fetch_chainlink_spot(%{chain: chain, feed_address: feed}, opts) do
    rpc = Keyword.get(opts, :rpc_url) || chain_rpc_url(chain)

    if is_binary(rpc) and rpc != "" do
      call_chainlink_rpc(rpc, feed, chain, Keyword.get(opts, :now_unix, System.os_time(:second)))
    else
      :error
    end
  end

  @doc "Decodes a 320-hex-character Chainlink `latestRoundData()` eth_call result."
  @spec decode_latest_round_data(String.t(), integer()) ::
          {:ok, %{price: float(), timestamp: DateTime.t()}} | :error
  def decode_latest_round_data("0x" <> hex, now_unix) when byte_size(hex) == 320 do
    with {:ok, <<_round::256, answer::signed-256, _started::256, updated::256, _answered::256>>} <-
           Base.decode16(hex, case: :mixed),
         true <- valid_round?(answer, updated, now_unix) do
      price = answer / :math.pow(10, @chainlink_decimals)
      {:ok, %{price: Float.round(price, 4), timestamp: DateTime.from_unix!(updated)}}
    else
      _invalid -> :error
    end
  end

  def decode_latest_round_data(_other, _now_unix), do: :error

  defp call_chainlink_rpc(rpc_url, feed, chain, now_unix) do
    payload = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "eth_call",
      "params" => [%{"to" => feed, "data" => @latest_round_data_selector}, "latest"]
    }

    case Req.post(rpc_url,
           json: payload,
           redirect: false,
           connect_options: [timeout: 3_000],
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: %{"result" => hex}}} when is_binary(hex) ->
        case decode_latest_round_data(hex, now_unix) do
          {:ok, decoded} -> {:ok, Map.put(decoded, :source, "chainlink_#{chain}")}
          :error -> :error
        end

      _unavailable ->
        :error
    end
  end

  defp valid_round?(answer, updated, now_unix) do
    answer > 0 and updated > 0 and updated <= now_unix + 60 and
      now_unix - updated <= @chainlink_max_age_seconds
  end

  defp maybe_attach_chainlink_spot(bars, stock, opts) do
    case fetch_chainlink_spot(stock, opts) do
      {:ok, spot} -> merge_spot_bar(bars, spot)
      :error -> bars
    end
  end

  defp merge_spot_bar(bars, %{price: price, timestamp: ts, source: source}) do
    spot_date = Date.to_iso8601(DateTime.to_date(ts))
    spot_bar = %{date: spot_date, timestamp: ts, close: price, source: source}

    case List.last(bars) do
      %{date: ^spot_date} ->
        List.replace_at(bars, -1, spot_bar)

      %{timestamp: last_ts} ->
        if DateTime.compare(ts, last_ts) == :gt, do: bars ++ [spot_bar], else: bars

      nil ->
        [spot_bar]
    end
  end

  defp parse_gecko_ohlcv(list, source, days) do
    list
    |> Enum.flat_map(&parse_gecko_row(&1, source))
    |> Enum.sort_by(&DateTime.to_unix(&1.timestamp))
    |> Enum.uniq_by(& &1.date)
    |> Enum.take(-days)
  end

  defp parse_gecko_row([epoch, _open, _high, _low, close | _rest], source)
       when is_integer(epoch) and is_number(close) and close > 0 do
    ts = DateTime.from_unix!(epoch)

    [
      %{
        date: Date.to_iso8601(DateTime.to_date(ts)),
        timestamp: ts,
        close: Float.round(close * 1.0, 4),
        source: source
      }
    ]
  end

  defp parse_gecko_row(_other, _source), do: []

  defp fallback_ticker({:ok, stock}, _base), do: {:ok, stock}
  defp fallback_ticker(:error, base), do: Map.fetch(@by_ticker, base)

  defp strip_quote_suffix(lower) do
    lower
    |> String.replace("/", "-")
    |> String.replace(~r/-(usd|usdc|usdg)$/, "")
  end

  defp chain_rpc_url("base") do
    Application.get_env(:chainagent, :base_read_rpc_url) || System.get_env("BASE_READ_RPC_URL")
  end

  defp chain_rpc_url("robinhood") do
    Application.get_env(:chainagent, :robinhood_read_rpc_url) ||
      System.get_env("ROBINHOOD_READ_RPC_URL")
  end

  defp chain_rpc_url(_other), do: nil
end
