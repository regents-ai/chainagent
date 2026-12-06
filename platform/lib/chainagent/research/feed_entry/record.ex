defmodule Chainagent.Research.FeedEntry.Record do
  @moduledoc """
  Writes `Chainagent.Research.FeedEntry` rows inside the same transaction as the
  change they record (`after_action`), never from PubSub alone.
  """

  require Ash.Query

  alias Chainagent.Actors.System
  alias Chainagent.Research.{Chain, Citation, FeedEntry, Link, Node, Revision}

  @system %System{}

  @doc "Records a newly published public chain."
  def chain_published(%Chain{visibility: :public} = chain) do
    source_id = latest_source_id(chain.id)

    create_entry(%{
      kind: :chain,
      actor_id: chain.owner_id,
      chain_id: chain.id,
      source_id: source_id
    })
  end

  def chain_published(_chain), do: :ok

  @doc "Records a move on an already-public chain when a new revision is written."
  def chain_move(%Chain{visibility: :public} = chain, %Revision{} = revision, changeset, result) do
    if changeset.action.name in [:create, :publish, :unpublish] do
      :ok
    else
      {before_sup, before_disp} = previous_counts(chain, revision.number)
      {after_sup, after_disp} = current_counts(chain, revision.snapshot)

      create_entry(%{
        kind: :move,
        actor_id: revision.changed_by_id,
        chain_id: chain.id,
        revision_id: revision.id,
        source_id: move_source_id(result),
        summary: move_summary(changeset, result),
        before_supporting: before_sup,
        before_disputing: before_disp,
        after_supporting: after_sup,
        after_disputing: after_disp
      })
    end
  end

  def chain_move(_chain, _revision, _changeset, _result), do: :ok

  @doc "Records a published Take (never individual strategy runs or trade receipts)."
  def take_published(%{status: :published} = take) do
    create_entry(%{
      kind: :take,
      actor_id: take.human_account_id,
      take_id: take.id
    })
  end

  def take_published(_take), do: :ok

  @doc "Records a person's data feed made public."
  def user_feed_published(%{visibility: :public} = feed) do
    create_entry(%{
      kind: :data_feed,
      actor_id: feed.owner_id,
      user_feed_id: feed.id
    })
  end

  def user_feed_published(_feed), do: :ok

  @doc "Records a site-wide Stream added to the Lake."
  def stream_added(stream) do
    create_entry(%{
      kind: :data_feed,
      stream_id: stream.id
    })
  end

  defp create_entry(attrs) do
    case Ash.create(FeedEntry, attrs, action: :record, actor: @system) do
      {:ok, _entry} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp latest_source_id(chain_id) do
    Citation
    |> Ash.Query.filter(node.chain_id == ^chain_id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read(actor: @system)
    |> case do
      {:ok, [%{source_id: source_id}]} -> source_id
      _other -> nil
    end
  end

  defp move_source_id(%Citation{source_id: source_id}), do: source_id

  defp move_source_id(%Node{kind: :evidence, id: node_id}) do
    Citation
    |> Ash.Query.filter(node_id == ^node_id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read(actor: @system)
    |> case do
      {:ok, [%{source_id: source_id}]} -> source_id
      _other -> nil
    end
  end

  defp move_source_id(_result), do: nil

  defp move_summary(%{action: %{name: :add}}, %Node{kind: :evidence, title: title}),
    do: truncate("Added evidence: #{title}")

  defp move_summary(%{action: %{name: :add}}, %Node{kind: :point, title: title}),
    do: truncate("Added point: #{title}")

  defp move_summary(%{action: %{name: :add}}, %Node{kind: :series, title: title}),
    do: truncate("Added series: #{title}")

  defp move_summary(%{action: %{name: :add}}, %Node{kind: :chain}),
    do: "Added chain reference"

  defp move_summary(%{action: %{name: :edit}}, %Node{title: title}) when is_binary(title),
    do: truncate("Edited node: #{title}")

  defp move_summary(%{action: %{name: :remove}}, %Node{title: title}) when is_binary(title),
    do: truncate("Removed node: #{title}")

  defp move_summary(%{action: %{name: :remove}}, %Node{}),
    do: "Removed node"

  defp move_summary(%{action: %{name: :add}}, %Citation{}),
    do: "Added source citation"

  defp move_summary(%{action: %{name: :remove}}, %Citation{}),
    do: "Removed source citation"

  defp move_summary(%{action: %{name: :add}}, %Link{relation: rel}),
    do: "Added #{rel} link"

  defp move_summary(%{action: %{name: :remove}}, %Link{relation: rel}),
    do: "Removed #{rel} link"

  defp move_summary(%{action: %{name: :edit}}, %Chain{}),
    do: "Updated chain"

  defp move_summary(%{action: %{name: :tie}}, %Chain{}),
    do: "Tied market to chain"

  defp move_summary(%{action: %{name: :untie}}, %Chain{}),
    do: "Untied market from chain"

  defp move_summary(_changeset, _result), do: "Updated chain"

  defp truncate(text), do: String.slice(text, 0, 290)

  defp previous_counts(chain, number) when number > 0 do
    prev_snapshot =
      Revision
      |> Ash.Query.filter(chain_id == ^chain.id and number == ^(number - 1))
      |> Ash.read_one(actor: @system)
      |> case do
        {:ok, %Revision{snapshot: snapshot}} -> snapshot
        _other -> nil
      end

    {att_sup, att_disp} = attachment_counts(chain)
    {link_sup, link_disp} = snapshot_link_counts(prev_snapshot)
    {att_sup + link_sup, att_disp + link_disp}
  end

  defp previous_counts(chain, _number), do: attachment_counts(chain)

  defp current_counts(chain, snapshot) do
    {att_sup, att_disp} = attachment_counts(chain)
    {link_sup, link_disp} = snapshot_link_counts(snapshot)
    {att_sup + link_sup, att_disp + link_disp}
  end

  defp attachment_counts(chain) do
    case Ash.load(chain, [:supporting_count, :disputing_count], actor: @system) do
      {:ok, loaded} -> {loaded.supporting_count || 0, loaded.disputing_count || 0}
      _other -> {0, 0}
    end
  end

  defp snapshot_link_counts(%{"links" => links}) when is_list(links) do
    sup = Enum.count(links, &(&1["relation"] == "supports"))
    disp = Enum.count(links, &(&1["relation"] == "contradicts"))
    {sup, disp}
  end

  defp snapshot_link_counts(_other), do: {0, 0}
end
