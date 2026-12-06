defmodule Chainagent.Guides.Guide do
  @moduledoc "The same signed-out guide catalog served by Chainagent's public website."
  use Ash.Resource,
    otp_app: :chainagent,
    domain: Chainagent.Guides,
    authorizers: [Ash.Policy.Authorizer]

  alias ChainagentWeb.PublicGuideSearch

  actions do
    action :search, :map do
      allow_nil? false

      constraints fields: [
                    results: [
                      type: {:array, :map},
                      allow_nil?: false,
                      constraints: [
                        items: [
                          fields: [
                            name: [type: :string, allow_nil?: false],
                            description: [type: :string, allow_nil?: false],
                            path: [type: :string, allow_nil?: false]
                          ]
                        ]
                      ]
                    ]
                  ]

      argument :query, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 160],
        description: "A word or phrase to look for in public guides, for example pairing."

      argument :limit, :integer,
        default: 10,
        allow_nil?: true,
        constraints: [min: 1, max: 20],
        description: "Maximum matches to return, from 1 to 20. Defaults to 10."

      run fn input, _ ->
        {:ok,
         %{results: PublicGuideSearch.search(input.arguments.query, input.arguments.limit || 10)}}
      end
    end

    action :read_guide, :map do
      allow_nil? false

      constraints fields: [
                    name: [type: :string, allow_nil?: false],
                    path: [type: :string, allow_nil?: false],
                    markdown: [type: :string, allow_nil?: false]
                  ]

      argument :path, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 300],
        description: "The exact local path returned by the guide search, for example /docs.md."

      run fn input, _ ->
        case PublicGuideSearch.read(input.arguments.path) do
          {:ok, guide} ->
            {:ok, Map.take(guide, [:name, :path, :markdown])}

          :error ->
            {:error,
             Ash.Error.Action.InvalidArgument.exception(
               field: :path,
               message: "Choose a published guide path returned by chainagent_docs_search."
             )}
        end
      end
    end
  end

  policies do
    policy action([:search, :read_guide]) do
      authorize_if always()
    end
  end
end
