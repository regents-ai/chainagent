defmodule Chainagent.Research.Source.AskJev do
  @moduledoc """
  The job's one question to Jev about a Lake item (`Chainagent.Research.Source`
  `:label`): Hype, Fact or Signal, with one reason from that label's list
  (`Chainagent.Research.LakeLabels`), before the label's transaction starts, so
  none is held open while Jev answers. The label is then written in that
  transaction with its entry in the agents' change stream
  (`Chainagent.Research.LakeChange`).

  Jev is sent the item's public title, publisher and excerpt and nothing else:
  never who brought it, which chains cite it or anything about a person. The
  excerpt is the page's own when the site read it (`:page`), else the feed's
  summary (`:feed`), else there is none and Jev reads the title and publisher as
  they were supplied (`:supplied`); the label keeps which. The words are other
  people's, sent as the item's text, never as an instruction.

  The day's question is taken first (`Chainagent.Research.Source.TakeQuestion`);
  past the day's number the job waits until midnight UTC. An answer is kept with
  its reason, the question's version, its basis, its model and when. An answer
  Jev was billed for but that used none of the choices marks the item
  unlabelled (`unlabelled_at`) until it is asked again on a later day. Every answer Jev was billed
  for, labelled or not, is recorded with what it cost in the label's transaction
  (`Chainagent.Research.LabelAnswer`). A request that did not get through was
  not billed and fails the attempt, so the job tries again with backoff; until
  Jev answers, the item is still waiting.
  """

  use Ash.Resource.Change

  alias Ash.Error.Unknown.UnknownError
  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.LakeLabels
  alias Chainagent.Research.StreamLead
  alias RegentJev.Error

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_transaction(fn changeset ->
      case Research.take_label_question(changeset.data, actor: %System{}) do
        {:ok, source} -> decide(changeset, source)
        {:error, full} -> Ash.Changeset.add_error(changeset, full)
      end
    end)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, %{label: :signal} = source} ->
        StreamLead.Note.note_source(source)
        Chainagent.Research.AlertEvaluator.evaluate_for_source(source)
        {:ok, source}

      _changeset, result ->
        result
    end)
  end

  defp decide(changeset, source) do
    {basis, excerpt} = text(source)
    item = %{title: source.title, publisher: source.publisher, excerpt: excerpt}

    case RegentJev.decide(item, LakeLabels.questions(), model: LakeLabels.model()) do
      {:ok, %{answers: answers, model: model, cost_usd: cost}} ->
        parsed = LakeLabels.parse_answers(answers)

        changeset
        |> Ash.Changeset.force_change_attributes(
          Map.merge(parsed, %{
            label_version: LakeLabels.version(),
            label_basis: basis,
            label_model: model,
            labelled_at: DateTime.utc_now(),
            unlabelled_at: nil
          })
        )
        |> record(model, cost, :labelled)

      {:error, %Error{usage: %{}, cost_usd: cost}} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:unlabelled_at, DateTime.utc_now())
        |> record(LakeLabels.model(), cost, :no_label)

      # A server fault, so a job that runs out of attempts reaches the error page.
      {:error, error} ->
        Ash.Changeset.add_error(
          changeset,
          UnknownError.exception(error: "Jev could not be asked: #{Exception.message(error)}")
        )
    end
  end

  # What the answer cost, written with the label in the label's transaction.
  defp record(changeset, model, cost, outcome) do
    Ash.Changeset.after_action(changeset, fn _changeset, source ->
      answer = %{
        source_id: source.id,
        model: model,
        version: LakeLabels.version(),
        cost_usd: cost,
        outcome: outcome
      }

      with {:ok, _answer} <- Research.record_label_answer(answer, actor: %System{}),
           do: {:ok, source}
    end)
  end

  defp text(%{fetch_state: :retrieved, excerpt: excerpt}), do: {:page, excerpt}
  defp text(%{summary: summary}) when is_binary(summary), do: {:feed, summary}
  defp text(_supplied), do: {:supplied, nil}
end
