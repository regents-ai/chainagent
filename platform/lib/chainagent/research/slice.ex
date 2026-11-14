defmodule Chainagent.Research.Slice do
  @moduledoc """
  A slice of time the Lake and the Feed are read by: an hour, a day or a week
  (from Monday), in UTC, from `starts_at` up to but not including `ends_at`.
  """

  @enforce_keys [:size, :starts_at, :ends_at]
  defstruct @enforce_keys

  @type size :: :hour | :day | :week
  @type t :: %__MODULE__{size: size(), starts_at: DateTime.t(), ends_at: DateTime.t()}

  @doc "The slice of `size` holding the moment `at`."
  @spec at(size(), DateTime.t()) :: t()
  def at(size, %DateTime{} = at) do
    at = DateTime.shift_zone!(at, "Etc/UTC")
    starts_at = start(size, at)
    %__MODULE__{size: size, starts_at: starts_at, ends_at: DateTime.add(starts_at, seconds(size))}
  end

  @doc "The slice of the same size just before."
  @spec previous(t()) :: t()
  def previous(%__MODULE__{size: size, starts_at: starts_at}),
    do: at(size, DateTime.add(starts_at, -1, :second))

  @doc "The slice of the same size just after."
  @spec next(t()) :: t()
  def next(%__MODULE__{size: size, ends_at: ends_at}), do: at(size, ends_at)

  @doc "Whether the slice holds the present moment."
  @spec current?(t()) :: boolean()
  def current?(%__MODULE__{} = slice),
    do: DateTime.compare(slice.ends_at, DateTime.utc_now()) == :gt

  defp seconds(:hour), do: 3_600
  defp seconds(:day), do: 86_400
  defp seconds(:week), do: 604_800

  defp start(:hour, at), do: %{at | minute: 0, second: 0, microsecond: {0, 6}}
  defp start(:day, at), do: DateTime.new!(DateTime.to_date(at), ~T[00:00:00.000000])

  defp start(:week, at) do
    day = DateTime.to_date(at)
    DateTime.new!(Date.add(day, 1 - Date.day_of_week(day)), ~T[00:00:00.000000])
  end
end
