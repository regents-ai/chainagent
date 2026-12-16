defmodule Chainagent.Research.DeckCodec do
  @moduledoc """
  Portable JSON and URL-token codec for shareable Signal Decks.

  Only public `Chainagent.Research.DataCatalog` feed keys and per-lane keyword
  shaping rules are ever serialized. Private feed URLs, secrets, and alert
  webhooks are omitted by construction.
  """

  alias Chainagent.Research.{DataCatalog, SignalFilter}

  @version 1
  @max_columns 16
  @max_token_bytes 8_192
  @max_name_length 80

  @type column_spec :: %{
          catalog_key: String.t(),
          include_keywords: String.t(),
          exclude_keywords: String.t(),
          highlight_keywords: String.t(),
          pinned: boolean()
        }

  @type deck_spec :: %{
          version: pos_integer(),
          name: String.t(),
          columns: [column_spec()]
        }

  @doc "Builds a shareable deck map from a user's saved public catalog feeds."
  @spec from_user_feeds([map()], String.t()) :: deck_spec()
  def from_user_feeds(feeds, name \\ "My Signal Deck") when is_list(feeds) do
    columns =
      feeds
      |> Enum.filter(fn feed ->
        Map.get(feed, :visibility) == :public and
          is_binary(Map.get(feed, :catalog_key)) and
          match?({:ok, _}, DataCatalog.fetch(feed.catalog_key))
      end)
      |> Enum.uniq_by(& &1.catalog_key)
      |> Enum.take(@max_columns)
      |> Enum.map(fn feed ->
        %{
          catalog_key: feed.catalog_key,
          include_keywords: SignalFilter.normalize_keywords(Map.get(feed, :include_keywords)),
          exclude_keywords: SignalFilter.normalize_keywords(Map.get(feed, :exclude_keywords)),
          highlight_keywords: SignalFilter.normalize_keywords(Map.get(feed, :highlight_keywords)),
          pinned: Map.get(feed, :pinned) == true
        }
      end)

    %{version: @version, name: clean_name(name), columns: columns}
  end

  @doc "Builds a shareable deck map from a list of public catalog keys."
  @spec from_catalog_keys([String.t()], String.t()) :: deck_spec()
  def from_catalog_keys(keys, name \\ "Signal Deck") when is_list(keys) do
    columns =
      keys
      |> Enum.filter(&match?({:ok, _}, DataCatalog.fetch(&1)))
      |> Enum.uniq()
      |> Enum.take(@max_columns)
      |> Enum.map(fn key ->
        %{
          catalog_key: key,
          include_keywords: "",
          exclude_keywords: "",
          highlight_keywords: "",
          pinned: false
        }
      end)

    %{version: @version, name: clean_name(name), columns: columns}
  end

  @doc "Converts a built-in starter deck from `DataCatalog.decks/0` into a canonical deck spec."
  @spec from_starter_deck(map()) :: deck_spec()
  def from_starter_deck(%{name: name, columns: columns}) do
    %{
      version: @version,
      name: clean_name(name),
      columns:
        columns
        |> Enum.filter(&match?({:ok, _}, DataCatalog.fetch(&1.catalog_key)))
        |> Enum.take(@max_columns)
        |> Enum.map(fn col ->
          %{
            catalog_key: col.catalog_key,
            include_keywords: SignalFilter.normalize_keywords(col[:include_keywords]),
            exclude_keywords: SignalFilter.normalize_keywords(col[:exclude_keywords]),
            highlight_keywords: SignalFilter.normalize_keywords(col[:highlight_keywords]),
            pinned: col[:pinned] == true
          }
        end)
    }
  end

  @doc "Encodes a deck spec as pretty-printed JSON."
  @spec encode_json(deck_spec()) :: String.t()
  def encode_json(deck) do
    deck
    |> to_wire_map()
    |> Jason.encode!(pretty: true)
  end

  @doc "Encodes a deck spec into a compact URL-safe base64 token."
  @spec encode_token(deck_spec()) :: String.t()
  def encode_token(deck) do
    deck
    |> to_wire_map()
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Decodes a deck from JSON, a share URL (`?deck=...` or `#deck=...`), or a bare
  base64url token. Rejects unknown feed keys and enforces size limits.
  """
  @spec decode(String.t() | nil) :: {:ok, deck_spec()} | {:error, atom()}
  def decode(nil), do: {:error, :empty}

  def decode(raw) when is_binary(raw) do
    trimmed = String.trim(raw)

    cond do
      trimmed == "" ->
        {:error, :empty}

      byte_size(trimmed) > @max_token_bytes * 2 ->
        {:error, :too_large}

      String.starts_with?(trimmed, "{") ->
        decode_json(trimmed)

      true ->
        trimmed
        |> extract_token()
        |> decode_token()
    end
  end

  def decode(_other), do: {:error, :invalid}

  @doc "Plain-English explanation for a deck decode error."
  @spec error_message(atom()) :: String.t()
  def error_message(:empty), do: "Paste a shared deck link or JSON first."
  def error_message(:too_large), do: "That deck payload is too large to import."
  def error_message(:unsupported_version), do: "Unsupported deck version."

  def error_message(:no_valid_columns),
    do: "No valid public catalog feeds were found in that deck."

  def error_message(_other), do: "Could not read that deck link or JSON."

  defp extract_token(raw) do
    case URI.parse(raw) do
      %URI{query: q, fragment: frag} when is_binary(q) or is_binary(frag) ->
        token_from_kv(q) || token_from_kv(frag) || raw

      _ ->
        raw
    end
  end

  defp token_from_kv(nil), do: nil

  defp token_from_kv(str) do
    case URI.decode_query(str) do
      %{"deck" => token} when is_binary(token) and token != "" -> token
      _ -> nil
    end
  end

  defp decode_token(token) when byte_size(token) > @max_token_bytes, do: {:error, :too_large}

  defp decode_token(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, json} -> decode_json(json)
      :error -> {:error, :invalid}
    end
  end

  defp decode_json(json) when byte_size(json) > @max_token_bytes * 2, do: {:error, :too_large}

  defp decode_json(json) do
    case Jason.decode(json) do
      {:ok, %{} = map} -> validate_payload(map)
      _other -> {:error, :invalid}
    end
  end

  defp validate_payload(%{"version" => @version, "columns" => columns} = map)
       when is_list(columns) do
    parsed =
      columns
      |> Enum.reduce([], &parse_column/2)
      |> Enum.reverse()
      |> Enum.uniq_by(& &1.catalog_key)
      |> Enum.take(@max_columns)

    if parsed == [] do
      {:error, :no_valid_columns}
    else
      {:ok,
       %{
         version: @version,
         name: clean_name(map["name"]),
         columns: parsed
       }}
    end
  end

  defp validate_payload(%{"version" => version}) when version != @version,
    do: {:error, :unsupported_version}

  defp validate_payload(_other), do: {:error, :invalid}

  defp parse_column(%{"catalog_key" => key} = col, acc) when is_binary(key) do
    case DataCatalog.fetch(key) do
      {:ok, _entry} ->
        spec = %{
          catalog_key: key,
          include_keywords: SignalFilter.normalize_keywords(col["include_keywords"]),
          exclude_keywords: SignalFilter.normalize_keywords(col["exclude_keywords"]),
          highlight_keywords: SignalFilter.normalize_keywords(col["highlight_keywords"]),
          pinned: col["pinned"] == true
        }

        [spec | acc]

      :error ->
        acc
    end
  end

  defp parse_column(_other, acc), do: acc

  defp to_wire_map(deck) do
    columns = Map.get(deck, :columns, [])

    %{
      "version" => @version,
      "name" => clean_name(Map.get(deck, :name)),
      "columns" => Enum.map(columns, &column_to_wire/1)
    }
  end

  defp column_to_wire(col) do
    %{
      "catalog_key" => col.catalog_key,
      "include_keywords" => SignalFilter.normalize_keywords(Map.get(col, :include_keywords)),
      "exclude_keywords" => SignalFilter.normalize_keywords(Map.get(col, :exclude_keywords)),
      "highlight_keywords" => SignalFilter.normalize_keywords(Map.get(col, :highlight_keywords)),
      "pinned" => Map.get(col, :pinned) == true
    }
  end

  defp clean_name(name) when is_binary(name) do
    cleaned =
      name
      |> String.replace(~r/[\x00-\x1F\x7F]+/, " ")
      |> String.trim()
      |> String.slice(0, @max_name_length)

    if cleaned == "", do: "Signal Deck", else: cleaned
  end

  defp clean_name(_other), do: "Signal Deck"
end
