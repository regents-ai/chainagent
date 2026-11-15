defmodule Chainagent.Research.Source.AskJev do
  @moduledoc """
  The job's one question to Jev about a Lake item (`Chainagent.Research.Source`
  `:label`): Hype, Fact or Signal (`Chainagent.Research.LakeLabels`), before the
  label's transaction starts, so none is held open while Jev answers. The label
  is then written in that transaction with its entry in the agents' change
  stream (`Chainagent.Research.LakeChange`).

  Jev is sent the item's title, publisher and summary and nothing else: never who
  brought it, which chains cite it or anything about a person. The words are
  other people's, sent as the item's text, never as an instruction.

  The day's question is taken first (`Chainagent.Research.Source.TakeQuestion`);
  past the day's number the job waits until midnight UTC. An answer is kept with its model and when. An
  answer Jev was billed for but that used none of the labels leaves the item
  unlabelled, since asking again would ask the same thing. A request that did not
  get through fails the attempt, so the job tries again with backoff. A server
  with no Jev key asks nothing and ends the job.
  """

  use Ash.Resource.Change

  alias Ash.Error.Unknown.UnknownError
  alias AshOban.Errors.CancelJob
  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.LakeLabels
  alias RegentJev.Error

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn changeset ->
      with true <- LakeLabels.asking?(),
           {:ok, source} <- Research.take_label_question(changeset.data, actor: %System{}) do
        decide(changeset, source)
      else
        false -> Ash.Changeset.add_error(changeset, CancelJob.exception(reason: :jev_not_set_up))
        {:error, full} -> Ash.Changeset.add_error(changeset, full)
      end
    end)
  end

  defp decide(changeset, source) do
    item = %{title: source.title, publisher: source.publisher, summary: source.summary}

    case RegentJev.decide(item, LakeLabels.questions(), model: LakeLabels.model()) do
      {:ok, %{answers: %{"label" => %{choice: choice}}, model: model}} ->
        Ash.Changeset.force_change_attributes(changeset, %{
          label: LakeLabels.label(choice),
          label_model: model,
          labelled_at: DateTime.utc_now()
        })

      {:error, %Error{usage: %{}}} ->
        changeset

      # A server fault, so a job that runs out of attempts reaches the error page.
      {:error, error} ->
        Ash.Changeset.add_error(
          changeset,
          UnknownError.exception(error: "Jev could not be asked: #{Exception.message(error)}")
        )
    end
  end
end
