defmodule Chainagent.Research.LakeLabels do
  @moduledoc """
  The labels Jev gives each new Lake item (`Chainagent.Research.Source`), the
  settings it is asked with, and the site's daily number of questions.

  Jev is asked only while the server has an OpenRouter key, as for notes
  (`Chainagent.Notes.Labels.asking?/0`); with none, a new item asks nothing and
  shows no label. The model and the site's daily number are set in
  `config/config.exs` under `:lake_labels`, apart from the notes' own.

  Each item is one question, counted on the day it was first asked
  (`label_asked_at`, UTC). The question is taken under a lock of the whole
  site's (`lock/0`), in the short transaction of `Source` `:take_question` that
  counts the day's questions (`asked_since/1`) and marks the item asked, so two
  jobs never both take the last one (`Chainagent.Research.Source.TakeQuestion`).
  """

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research.Source

  @choices %{
    "hype" => "Noise, repetition or promotion.",
    "fact" => "Something that happened or was measured.",
    "signal" => "A sign that something is about to change."
  }
  @labels %{"hype" => :hype, "fact" => :fact, "signal" => :signal}
  @instructions "Is this item Hype, Fact or Signal?"
  @lock_key :erlang.phash2({__MODULE__, :daily_questions})

  @doc "Whether the server can ask Jev."
  @spec asking?() :: boolean()
  defdelegate asking?, to: Chainagent.Notes.Labels

  @doc "What Jev is asked about every item, keyed by the name its answer comes back under."
  @spec questions() :: %{String.t() => RegentJev.question()}
  def questions, do: %{"label" => %{instructions: @instructions, choices: @choices}}

  @doc "The label Jev's answer names."
  @spec label(String.t()) :: :hype | :fact | :signal
  def label(choice), do: Map.fetch!(@labels, choice)

  @doc "The model Jev is asked with."
  @spec model() :: String.t()
  def model, do: Keyword.fetch!(settings(), :model)

  @doc "How many items the whole site may ask Jev about each day (UTC)."
  @spec daily_questions() :: pos_integer()
  def daily_questions, do: Keyword.fetch!(settings(), :daily_questions)

  @doc "Takes the daily number's lock until the current transaction ends."
  @spec lock() :: :ok
  def lock do
    Chainagent.Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock_key])
    :ok
  end

  @doc """
  How many items were first asked about from `since` on, whoever brought them.
  Only the number leaves.
  """
  @spec asked_since(DateTime.t()) :: non_neg_integer()
  def asked_since(since) do
    Source
    |> Ash.Query.filter(label_asked_at >= ^since)
    |> Ash.count!(actor: %System{})
  end

  defp settings, do: Application.fetch_env!(:chainagent, :lake_labels)
end
