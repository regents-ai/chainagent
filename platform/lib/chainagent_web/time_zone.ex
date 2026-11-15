defmodule ChainagentWeb.TimeZone do
  @moduledoc """
  Times shown in the reader's own zone. Every time is kept in UTC and slices keep
  their UTC boundaries (`Chainagent.Research.Slice`); only what a page shows
  changes.

  The zone is the browser's zone name, sent with the page's connection
  (`time_zone` in the socket's connect params, `assets/js/app.ts`), taken only
  when the zone database (`Tz.TimeZoneDatabase`) knows it. A page's first render,
  before it connects, shows UTC, and so does a name the database does not know.
  Nothing about it is stored.
  """

  alias Chainagent.Research.Slice
  alias ChainagentWeb.Components.ChainParts

  @utc "Etc/UTC"

  @type zone :: String.t()

  @doc "The reader's zone, from the page's connection; UTC until it connects, or for a zone not known."
  @spec of(Phoenix.LiveView.Socket.t()) :: zone()
  def of(socket) do
    with %{"time_zone" => zone} when is_binary(zone) <-
           Phoenix.LiveView.get_connect_params(socket),
         {:ok, _local} <- DateTime.shift_zone(DateTime.utc_now(), zone) do
      zone
    else
      _unknown -> @utc
    end
  end

  @doc "UTC, the zone a page shows until it knows the reader's."
  @spec utc() :: zone()
  def utc, do: @utc

  @doc "The day `at` falls on in `zone`, as `15 Nov 2026`."
  @spec date(DateTime.t(), zone()) :: String.t()
  def date(%DateTime{} = at, zone),
    do: at |> local(zone) |> DateTime.to_date() |> ChainParts.date()

  @doc "The time of day of `at` in `zone`, as `19:00`."
  @spec clock(DateTime.t(), zone()) :: String.t()
  def clock(%DateTime{} = at, zone), do: at |> local(zone) |> Calendar.strftime("%H:%M")

  @doc "The moment `at` in `zone`, as `15 Nov 2026, 19:00 EST`."
  @spec moment(DateTime.t(), zone()) :: String.t()
  def moment(%DateTime{} = at, zone) do
    local = local(at, zone)

    "#{ChainParts.date(DateTime.to_date(local))}, #{Calendar.strftime(local, "%H:%M")} #{local.zone_abbr}"
  end

  @doc """
  The slice as a reader in `zone` names it. An hour is its day and its two
  clock times. A day or a week whose UTC boundaries fall on the reader's
  midnight is its days; otherwise it is its local start and end, so the UTC
  boundaries stay plain: the day 15 Nov in New York is `14 Nov 2026, 19:00 – 15
  Nov, 19:00 EST`.
  """
  @spec slice_name(Slice.t(), zone()) :: String.t()
  def slice_name(%Slice{size: :hour} = slice, zone) do
    {from, to} = ends(slice, zone)

    with_zones(
      "#{ChainParts.date(DateTime.to_date(from))}, #{hm(from)}",
      hm(to),
      from,
      to,
      "–"
    )
  end

  def slice_name(%Slice{} = slice, zone) do
    {from, to} = ends(slice, zone)

    if midnight?(from) and midnight?(to),
      do: days(slice.size, from, to),
      else:
        with_zones(
          "#{ChainParts.date(DateTime.to_date(from))}, #{hm(from)}",
          Calendar.strftime(to, "%-d %b, %H:%M"),
          from,
          to,
          " – "
        )
  end

  defp days(:day, from, _to), do: "#{ChainParts.date(DateTime.to_date(from))} #{from.zone_abbr}"

  defp days(:week, from, to) do
    last = to |> DateTime.to_date() |> Date.add(-1)
    "#{ChainParts.date(DateTime.to_date(from))} – #{ChainParts.date(last)} #{from.zone_abbr}"
  end

  # The zone named once, or at each end when the clocks change inside the slice.
  defp with_zones(start, finish, from, to, between) do
    if from.zone_abbr == to.zone_abbr,
      do: "#{start}#{between}#{finish} #{to.zone_abbr}",
      else: "#{start} #{from.zone_abbr}#{between}#{finish} #{to.zone_abbr}"
  end

  defp ends(%Slice{starts_at: starts_at, ends_at: ends_at}, zone),
    do: {local(starts_at, zone), local(ends_at, zone)}

  defp midnight?(local), do: {local.hour, local.minute} == {0, 0}

  defp hm(local), do: Calendar.strftime(local, "%H:%M")

  defp local(at, zone), do: DateTime.shift_zone!(at, zone)
end
