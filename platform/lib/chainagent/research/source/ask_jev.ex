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
  its reason, the question's version, its basis, its model, what it cost and
  when. An answer Jev was billed for but that used none of the choices leaves
  the item unlabelled until it is asked again on a later day. A request that did not get
  through fails the attempt, so the job tries again with backoff.
  """

  use Ash.Resource.Change

  alias Ash.Error.Unknown.UnknownError
  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.LakeLabels
  alias RegentJev.Error

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn changeset ->
      case Research.take_label_question(changeset.data, actor: %System{}) do
        {:ok, source} -> decide(changeset, source)
        {:error, full} -> Ash.Changeset.add_error(changeset, full)
      end
    end)
  end

  defp decide(changeset, source) do
    {basis, excerpt} = text(source)
    item = %{title: source.title, publisher: source.publisher, excerpt: excerpt}

    case RegentJev.decide(item, LakeLabels.questions(), model: LakeLabels.model()) do
      {:ok, %{answers: %{"label" => %{choice: choice}}, model: model, cost_usd: cost}} ->
        {label, reason} = LakeLabels.answer(choice)

        Ash.Changeset.force_change_attributes(changeset, %{
          label: label,
          label_reason: reason,
          label_version: LakeLabels.version(),
          label_basis: basis,
          label_model: model,
          label_cost: cost,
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

  defp text(%{fetch_state: :retrieved, excerpt: excerpt}), do: {:page, excerpt}
  defp text(%{summary: summary}) when is_binary(summary), do: {:feed, summary}
  defp text(_supplied), do: {:supplied, nil}
end
