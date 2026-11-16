defmodule Chainagent.Research.LakeLabels do
  @moduledoc """
  The labels Jev gives each Lake item (`Chainagent.Research.Source`), each with
  one reason from its own short list, the question it is asked, the settings it
  is asked with, and the site's daily number of questions.

  The question is one choice: each choice names a label and its reason together,
  so the reason always belongs to the label, and nothing Jev writes in its own
  words is kept. The wording is versioned (`version/0`), and each label keeps the
  version it was asked with.

  | Label | Reasons |
  | --- | --- |
  | Hype | `promotion`, `repetition`, `opinion` |
  | Fact | `event`, `measurement`, `official_record` |
  | Signal | `early_sign`, `market_move`, `stated_plan` |

  Jev is asked only while the server has an OpenRouter key, as for notes
  (`Chainagent.Notes.Labels.asking?/0`); with none, an item waits and shows no
  label. The model and the site's daily number are set in `config/config.exs`
  under `:lake_labels`, apart from the notes' own.

  Each question is counted on the day it was taken (`label_asked_at`, UTC). The
  question is taken under a lock of the whole site's (`lock/0`), in the short
  transaction of `Source` `:take_question` that counts the day's questions
  (`asked_today/0`) and marks the item asked, so two jobs never both take the
  last one (`Chainagent.Research.Source.TakeQuestion`).
  """

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research.Source

  @version 1
  @instructions """
  Is this item mainly Hype (promotion, repetition, attention-seeking, little new \
  substance), Fact (a report or measurement of something that happened) or Signal \
  (an observable development that may point to a change ahead)? Pick the one choice \
  naming its label and the main reason for it.\
  """
  @choices %{
    "hype_promotion" => "Hype, mainly promotion of a product, a person or a cause.",
    "hype_repetition" => "Hype, mainly repeating news already reported, with little new.",
    "hype_opinion" => "Hype, mainly opinion or reaction without new facts.",
    "fact_event" => "Fact: it reports an event, something that happened.",
    "fact_measurement" => "Fact: it reports a measurement, a figure or a result.",
    "fact_official_record" =>
      "Fact: it is or reports an official record, such as a filing, a ruling or a statement.",
    "signal_early_sign" => "Signal: an early, observable sign that something may change.",
    "signal_market_move" => "Signal: a move in a market or in prices that may point to a change.",
    "signal_stated_plan" =>
      "Signal: someone states a plan or an intention that may change what comes next."
  }
  @answers %{
    "hype_promotion" => {:hype, :promotion},
    "hype_repetition" => {:hype, :repetition},
    "hype_opinion" => {:hype, :opinion},
    "fact_event" => {:fact, :event},
    "fact_measurement" => {:fact, :measurement},
    "fact_official_record" => {:fact, :official_record},
    "signal_early_sign" => {:signal, :early_sign},
    "signal_market_move" => {:signal, :market_move},
    "signal_stated_plan" => {:signal, :stated_plan}
  }
  @lock_key :erlang.phash2({__MODULE__, :daily_questions})

  @doc "Whether the server can ask Jev."
  @spec asking?() :: boolean()
  defdelegate asking?, to: Chainagent.Notes.Labels

  @doc "What Jev is asked about every item, keyed by the name its answer comes back under."
  @spec questions() :: %{String.t() => RegentJev.question()}
  def questions, do: %{"label" => %{instructions: @instructions, choices: @choices}}

  @doc "The label and the reason Jev's answer names."
  @spec answer(String.t()) :: {:hype | :fact | :signal, atom()}
  def answer(choice), do: Map.fetch!(@answers, choice)

  @doc "The version of the question's wording, kept with each label."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc "The model Jev is asked with."
  @spec model() :: String.t()
  def model, do: Keyword.fetch!(settings(), :model)

  @doc "How many items the whole site may ask Jev about each day (UTC)."
  @spec daily_questions() :: pos_integer()
  def daily_questions, do: Keyword.fetch!(settings(), :daily_questions)

  @doc """
  When the day's questions started: midnight UTC today. The one boundary for
  which items are asked today and how many were.
  """
  @spec today() :: DateTime.t()
  def today, do: DateTime.new!(Date.utc_today(), ~T[00:00:00])

  @doc "Takes the daily number's lock until the current transaction ends."
  @spec lock() :: :ok
  def lock do
    Chainagent.Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock_key])
    :ok
  end

  @doc """
  How many items were asked about today (`today/0`), whoever brought them. Only
  the number leaves.
  """
  @spec asked_today() :: non_neg_integer()
  def asked_today do
    Source
    |> Ash.Query.filter(label_asked_at >= ^today())
    |> Ash.count!(actor: %System{})
  end

  defp settings, do: Application.fetch_env!(:chainagent, :lake_labels)
end
