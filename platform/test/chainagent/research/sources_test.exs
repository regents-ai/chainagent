defmodule Chainagent.Research.SourcesTest do
  # Invariant: the site keeps one source per link, so any spelling of a link
  # already here answers that source as it was first supplied; only http(s)
  # links are taken; everyone reads sources and only signed-in people (or their
  # paired agents) add them.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.Actors.System
  alias Chainagent.Research

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "any spelling of a link answers the source first supplied for it" do
    {someone, account} = person()
    {other, _} = person()

    first =
      Research.find_or_create_source!(
        %{url: "https://news.example.com/strike?id=7", title: "Strike", publisher: "Example"},
        actor: someone
      )

    for {spelling, actor} <- [
          {"HTTPS://NEWS.example.com:443/strike/?utm_source=x&id=7#top", other},
          {"https://news.example.com/strike?id=7&UTM_medium=y", paired_agent(account)}
        ] do
      again = Research.find_or_create_source!(%{url: spelling, title: "Other"}, actor: actor)

      assert {again.id, again.url, again.title, again.publisher} ==
               {first.id, "https://news.example.com/strike?id=7", "Strike", "Example"}
    end

    assert %{fetch_state: :link_supplied} = Research.get_source!(first.id, actor: %System{})
  end

  test "a link that is not http(s) is refused on its url" do
    {someone, _} = person()

    for url <- ["ftp://example.com/a", "javascript:alert(1)", "example.com/a"] do
      assert {:error, %Ash.Error.Invalid{errors: [%{field: :url}]}} =
               Research.find_or_create_source(%{url: url, title: "Strike"}, actor: someone)
    end
  end

  test "a visitor who is not signed in adds no source" do
    assert {:error, %Ash.Error.Forbidden{}} =
             Research.find_or_create_source(%{url: "https://example.com/", title: "Strike"},
               actor: nil
             )
  end
end
