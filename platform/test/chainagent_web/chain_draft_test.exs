defmodule ChainagentWeb.ChainDraftTest do
  use ExUnit.Case, async: true

  alias ChainagentWeb.ChainDraft

  test "copy preserves punctuation and the retry key changes only with the draft" do
    draft = ChainDraft.start("rates")

    fields = %{
      "title" => "A reader’s 'draft'",
      "claim" => ~S|A "quoted" claim with $ and ` marks.|,
      "mode" => "reporting"
    }

    changed = ChainDraft.edit(draft, fields)
    edited = ChainDraft.edit(changed, fields)
    refute edited.operation_id == draft.operation_id
    assert edited.operation_id == changed.operation_id

    [request, json] =
      ChainDraft.request_template(ChainDraft.fields(edited), edited.operation_id)
      |> String.split("\n")

    assert request == "Sign POST " <> ChainagentWeb.PublicDocuments.url("/api/v1/chains")
    assert Map.take(Jason.decode!(json), Map.keys(fields)) == fields
  end

  test "invalid modes and empty notes leave the draft alone; excluded notes stay out of the outline" do
    draft = ChainDraft.start("blank")
    assert ChainDraft.add(draft, %{"kind" => "Fact", "text" => " "}) == draft
    assert ChainDraft.edit(draft, %{"title" => "", "claim" => "", "mode" => "invalid"}) == draft
    next = ChainDraft.add(draft, %{"kind" => "Signal", "text" => " Check demand "})
    assert ChainDraft.fields(next)["description"] == "Signal · Check demand"

    assert next |> ChainDraft.toggle("1") |> ChainDraft.fields() |> Map.fetch!("description") ==
             ""
  end
end
