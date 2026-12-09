defmodule ChainagentWeb.Format do
  @moduledoc """
  Shared UI formatters for counts, plurals, percentages, decimals, status
  labels, word-safe snippets, and compact URL labels.
  """

  @doc "Formats an integer with thousands commas (e.g. 1284 -> \"1,284\")."
  @spec int(integer() | nil) :: String.t()
  def int(nil), do: "0"
  def int(n) when is_integer(n) and n < 0, do: "-" <> int(-n)

  def int(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> add_commas()
  end

  def int(other), do: to_string(other)

  @doc ~S(Formats an integer with a singular or plural noun, e.g. "1 arrival" or "1,284 arrivals".)
  @spec count(integer(), String.t(), String.t()) :: String.t()
  def count(1, singular, _plural), do: "1 #{singular}"
  def count(-1, singular, _plural), do: "-1 #{singular}"
  def count(n, _singular, plural) when is_integer(n), do: "#{int(n)} #{plural}"
  def count(_n, _singular, plural), do: "0 #{plural}"

  @doc """
  Formats a Decimal, float, or integer as a clean percentage with thousands
  commas and up to 2 decimal places. Supports `signed: true` without ever
  producing double signs (`+-`).
  """
  @spec percent(Decimal.t() | number() | nil, keyword()) :: String.t()
  def percent(val, opts \\ [])
  def percent(nil, _opts), do: "N/A"

  def percent(val, opts) do
    signed? = Keyword.get(opts, :signed, false)
    dec = to_decimal(val) |> Decimal.round(2)
    neg? = Decimal.negative?(dec)
    pos? = Decimal.positive?(dec)
    abs_dec = Decimal.abs(dec)
    formatted = format_decimal_string(Decimal.to_string(abs_dec, :normal), false)

    prefix =
      cond do
        neg? -> "-"
        signed? and pos? -> "+"
        true -> ""
      end

    prefix <> formatted <> "%"
  end

  @doc """
  Formats a Decimal or number with thousands commas and strips meaningless
  trailing zeros (e.g. `3000.0000` -> `"3,000"`, `0.00012345` -> `"0.00012345"`).
  """
  @spec decimal(Decimal.t() | number() | nil, keyword()) :: String.t()
  def decimal(val, opts \\ [])
  def decimal(nil, _opts), do: ""

  def decimal(val, opts) do
    max_dp = Keyword.get(opts, :max_dp)
    dec = to_decimal(val)
    dec = if is_integer(max_dp), do: Decimal.round(dec, max_dp), else: dec
    neg? = Decimal.negative?(dec)
    abs_str = dec |> Decimal.abs() |> Decimal.to_string(:normal)
    prefix = if neg?, do: "-", else: ""
    prefix <> format_decimal_string(abs_str, true)
  end

  @doc "Truncates text at a word boundary with an ellipsis when over `max` graphemes."
  @spec truncate(String.t() | nil, pos_integer()) :: String.t()
  def truncate(nil, _max), do: ""

  def truncate(text, max) when is_binary(text) and is_integer(max) and max > 1 do
    clean = text |> String.replace(~r/\s+/u, " ") |> String.trim()

    if String.length(clean) <= max do
      clean
    else
      slice = String.slice(clean, 0, max - 1)

      trimmed =
        case Regex.run(~r/^(.*\S)\s+\S*$/u, slice) do
          [_, head] when byte_size(head) >= div(max, 2) -> head
          _ -> String.trim_trailing(slice)
        end

      trimmed <> "…"
    end
  end

  @doc "Renders a long URL as host + compact tail (`example.com/.../v12-final`)."
  @spec short_url(String.t() | nil, pos_integer()) :: String.t()
  def short_url(url, max \\ 48)
  def short_url(nil, _max), do: ""

  def short_url(url, max) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host, path: path} when is_binary(host) and host != "" ->
        compact_host_path(host, path || "", max)

      _other ->
        truncate(url, max)
    end
  end

  @doc "Humanizes internal status and delivery atoms for UI copy."
  @spec status_label(atom() | String.t() | nil) :: String.t()
  def status_label(:published), do: "Published"
  def status_label(:draft), do: "Draft"
  def status_label(:archived), do: "Archived"
  def status_label(:pending), do: "Pending"
  def status_label(:active), do: "Active"
  def status_label(:paused), do: "Paused"
  def status_label(:ended), do: "Ended"
  def status_label(:removed), do: "Removed"
  def status_label(:unsubscribed), do: "Unsubscribed"
  def status_label(:in_app), do: "In-app"
  def status_label(:webhook_ok), do: "Webhook delivered"
  def status_label(:webhook_failed), do: "Webhook failed"
  def status_label(:sent), do: "Sent"
  def status_label(:failed), do: "Failed"
  def status_label(nil), do: "Unknown"

  def status_label(atom) when is_atom(atom),
    do: atom |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()

  def status_label(text) when is_binary(text),
    do: text |> String.replace("_", " ") |> String.capitalize()

  defp compact_host_path(host, path, _max) when path in ["", "/"], do: host

  defp compact_host_path(host, path, max) do
    full = host <> path

    if String.length(full) <= max do
      full
    else
      tail =
        path
        |> String.split("/", trim: true)
        |> List.last()
        |> to_string()
        |> String.slice(-24, 24)

      if tail == "", do: host, else: "#{host}/…/#{tail}"
    end
  end

  defp to_decimal(%Decimal{} = d), do: d
  defp to_decimal(n) when is_integer(n), do: Decimal.new(n)
  defp to_decimal(n) when is_float(n), do: Decimal.from_float(n)
  defp to_decimal(s) when is_binary(s), do: Decimal.new(s)

  defp format_decimal_string(str, strip_trailing?) do
    case String.split(str, ".", parts: 2) do
      [whole] ->
        add_commas(whole)

      [whole, frac] ->
        frac =
          if strip_trailing?,
            do: String.trim_trailing(frac, "0"),
            else: trim_excess_zeros(frac)

        if frac == "", do: add_commas(whole), else: add_commas(whole) <> "." <> frac
    end
  end

  defp trim_excess_zeros(frac) do
    trimmed = String.trim_trailing(frac, "0")
    if trimmed == "", do: "", else: trimmed
  end

  defp add_commas(digits) do
    digits
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end
end
