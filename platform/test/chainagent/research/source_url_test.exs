defmodule Chainagent.Research.SourceUrlTest do
  # Invariant: every spelling of one link normalises to the same text, that text
  # normalises to itself, and only http(s) links with a host are taken.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Chainagent.Research.SourceUrl

  doctest SourceUrl

  property "every spelling of a link normalises to its one spelling" do
    check all(link <- link(), spelling <- spelling(link), max_runs: 300) do
      assert SourceUrl.normalize(canonical(link)) == {:ok, canonical(link)}
      assert SourceUrl.normalize(spelling) == {:ok, canonical(link)}
    end
  end

  property "normalising a normalised link gives it back" do
    check all(text <- one_of([bind(link(), &spelling/1), loose_text()]), max_runs: 500) do
      case SourceUrl.normalize(text) do
        {:ok, url} -> assert SourceUrl.normalize(url) == {:ok, url}
        :error -> :ok
      end
    end
  end

  property "links that are not http(s) with a host are refused" do
    check all(
            scheme <- member_of(~w(ftp mailto javascript data file ws)),
            rest <- string(:alphanumeric, min_length: 1),
            max_runs: 50
          ) do
      assert SourceUrl.normalize("#{scheme}://#{rest}.example/#{rest}") == :error
    end

    for text <- ["", "   ", "news.example.com/a", "https://", "https://user:pw@example.com/a"],
        do: assert(SourceUrl.normalize(text) == :error)
  end

  # A link in parts, already in its one spelling.
  defp link do
    gen all(
          scheme <- member_of(~w(http https)),
          labels <- list_of(label(), min_length: 1, max_length: 3),
          tld <- member_of(~w(com org news io)),
          port <- one_of([constant(nil), integer(1024..65_535)]),
          segments <- list_of(segment(), max_length: 4),
          params <- list_of({key(), segment()}, max_length: 3)
        ) do
      %{
        scheme: scheme,
        host: Enum.join(labels ++ [tld], "."),
        port: port,
        segments: segments,
        params: params
      }
    end
  end

  defp canonical(link) do
    port = if link.port, do: ":#{link.port}", else: ""
    query = if link.params == [], do: "", else: "?" <> join_params(link.params)
    "#{link.scheme}://#{link.host}#{port}/#{Enum.join(link.segments, "/")}#{query}"
  end

  # The same link spelled another way: cased scheme and host, its default port,
  # trailing slashes, tracking parameters anywhere, empty parameters, a fragment.
  defp spelling(link) do
    gen all(
          upper_scheme? <- boolean(),
          upper_host? <- boolean(),
          default_port? <- boolean(),
          slashes <- integer(0..2),
          tracking <- list_of({tracking_key(), segment()}, max_length: 3),
          positions <- list_of(integer(0..3), length: 3),
          empties? <- boolean(),
          fragment <- one_of([constant(nil), string(:alphanumeric)])
        ) do
      scheme = if upper_scheme?, do: String.upcase(link.scheme), else: link.scheme
      host = if upper_host?, do: String.upcase(link.host), else: link.host

      port =
        cond do
          link.port -> ":#{link.port}"
          default_port? -> if link.scheme == "http", do: ":80", else: ":443"
          true -> ""
        end

      path = "/" <> Enum.join(link.segments, "/") <> String.duplicate("/", slashes)

      params =
        tracking
        |> Enum.zip(positions)
        |> Enum.reduce(link.params, fn {param, at}, params ->
          List.insert_at(params, at, param)
        end)

      query =
        case {params, empties?} do
          {[], false} -> ""
          {[], true} -> "?"
          {params, false} -> "?" <> join_params(params)
          {params, true} -> "?&" <> join_params(params) <> "&"
        end

      fragment = if fragment, do: "#" <> fragment, else: ""
      "#{scheme}://#{host}#{port}#{path}#{query}#{fragment}"
    end
  end

  # Text that may or may not be a link: arbitrary paths, queries and fragments.
  defp loose_text do
    gen all(
          scheme <- member_of(~w(http https HTTP ftp)),
          rest <- string(:printable, max_length: 40)
        ) do
      "#{scheme}://#{rest}"
    end
  end

  defp label, do: string([?a..?z, ?0..?9], min_length: 1, max_length: 8)
  defp segment, do: string([?a..?z, ?A..?Z, ?0..?9, ?-, ?_, ?.], min_length: 1, max_length: 8)

  defp key do
    filter(string([?a..?z], min_length: 1, max_length: 6), &(not String.starts_with?(&1, "utm_")))
  end

  defp tracking_key do
    gen all(
          name <- member_of(~w(source medium campaign)),
          prefix <- member_of(~w(utm_ UTM_ Utm_))
        ) do
      prefix <> name
    end
  end

  defp join_params(params),
    do: Enum.map_join(params, "&", fn {key, value} -> "#{key}=#{value}" end)
end
