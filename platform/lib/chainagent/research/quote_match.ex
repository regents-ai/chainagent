defmodule Chainagent.Research.QuoteMatch do
  @moduledoc """
  Pure, deterministic check that a citation's quoted passage appears verbatim on
  the cited page (`match?/2`). Normalizes whitespace, casing, typographic quote
  marks and dashes without any model call, so spacing or curly-quote differences
  match while paraphrases fail cleanly.
  """

  @double_quotes ~r/[\x{201C}\x{201D}\x{201E}\x{201F}\x{00AB}\x{00BB}]/u
  @single_quotes ~r/[\x{2018}\x{2019}\x{201A}\x{201B}\x{02BC}]/u
  @dashes ~r/[\x{2010}\x{2011}\x{2012}\x{2013}\x{2014}\x{2015}\x{2212}]/u
  @zero_width ~r/[\x{200B}\x{200C}\x{200D}\x{FEFF}]/u
  @whitespace ~r/[\s\x{00A0}]+/u

  @doc "Normalizes `text` for exact passage matching: quotes, dashes, whitespace and case."
  @spec normalize(String.t() | nil) :: String.t()
  def normalize(nil), do: ""

  def normalize(text) when is_binary(text) do
    text
    |> String.replace(@zero_width, "")
    |> String.replace(@double_quotes, "\"")
    |> String.replace(@single_quotes, "'")
    |> String.replace(@dashes, "-")
    |> String.replace(@whitespace, " ")
    |> String.trim()
    |> String.downcase()
  end

  @doc """
  Returns `true` when `quote_text` appears as a contiguous normalized passage in
  `page_text`, and `false` for paraphrases, missing text or empty quotes.
  """
  @spec match?(String.t() | nil, String.t() | nil) :: boolean()
  def match?(quote_text, page_text) do
    needle = quote_text |> normalize() |> strip_enclosing_quotes()
    haystack = normalize(page_text)
    needle != "" and haystack != "" and String.contains?(haystack, needle)
  end

  defp strip_enclosing_quotes(text) do
    cond do
      String.length(text) >= 2 and String.starts_with?(text, "\"") and
          String.ends_with?(text, "\"") ->
        text |> String.slice(1..-2//1) |> String.trim()

      String.length(text) >= 2 and String.starts_with?(text, "'") and String.ends_with?(text, "'") ->
        text |> String.slice(1..-2//1) |> String.trim()

      true ->
        text
    end
  end
end
