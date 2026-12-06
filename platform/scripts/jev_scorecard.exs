# Jev Lake-label Scorecard Runner
#
# Standalone local benchmark script (not part of `make check`, not a test file).
# Evaluates Chainagent's Lake labeller (`Chainagent.Research.LakeLabels`) against
# the agreed public Lake items in `priv/scorecard/lake_items.json`, printing
# model, label version, overall accuracy, per-label precision/recall/F1, and a
# 3x3 confusion matrix.
#
# Usage:
#   mix run scripts/jev_scorecard.exs                 # live Jev Decision API run
#   mix run scripts/jev_scorecard.exs --limit 25      # evaluate first 25 items
#   mix run scripts/jev_scorecard.exs --dry-run       # offline schema + distribution check

alias Chainagent.Research.LakeLabels

defmodule JevScorecard do
  @labels ~w(fact signal hype)a
  @dataset Path.expand("../priv/scorecard/lake_items.json", __DIR__)

  def run(argv) do
    {opts, _rest, _invalid} =
      OptionParser.parse(argv, strict: [dry_run: :boolean, limit: :integer, file: :string])

    file = Keyword.get(opts, :file, @dataset)
    dry_run? = Keyword.get(opts, :dry_run, false)
    limit = Keyword.get(opts, :limit)

    payload = file |> File.read!() |> Jason.decode!()
    items = payload["items"] || []
    items = if limit, do: Enum.take(items, limit), else: items

    IO.puts("Jev Lake Scorecard")
    IO.puts("Dataset: #{file} (#{length(items)} items, version #{payload["version"]})")
    IO.puts("Label version: #{LakeLabels.version()}")

    if dry_run? do
      print_distribution(items)
    else
      evaluate_live(items)
    end
  end

  defp print_distribution(items) do
    by_label = Enum.frequencies_by(items, & &1["agreed_label"])
    by_feed = Enum.frequencies_by(items, & &1["feed"])

    IO.puts("Mode: dry-run (offline schema & balance verification)")
    IO.puts("Agreed labels: #{inspect(by_label)}")
    IO.puts("Feeds covered: #{map_size(by_feed)} (#{Enum.join(Map.keys(by_feed) |> Enum.sort(), ", ")})")

    invalid =
      Enum.reject(items, fn item ->
        item["agreed_label"] in ~w(fact signal hype) and
          is_binary(item["title"]) and item["title"] != "" and
          is_binary(item["publisher"]) and item["publisher"] != "" and
          is_binary(item["excerpt"]) and item["excerpt"] != ""
      end)

    if invalid != [] do
      Mix.raise("Found #{length(invalid)} invalid scorecard items")
    end

    IO.puts("Schema check: OK (#{length(items)} valid items)")
  end

  defp evaluate_live(items) do
    unless LakeLabels.asking?() do
      Mix.raise("Jev API key is not configured. Run with direnv or pass --dry-run.")
    end

    questions = LakeLabels.questions()
    model_setting = LakeLabels.model()

    results =
      Enum.map(items, fn item ->
        agreed = String.to_existing_atom(item["agreed_label"])

        prompt =
          "Title: #{item["title"]}\nPublisher: #{item["publisher"]}\nExcerpt: #{item["excerpt"]}"

        case RegentJev.decide(prompt, questions, model: model_setting) do
          {:ok, %{answers: answers, model: model}} ->
            parsed = LakeLabels.parse_answers(answers)
            %{agreed: agreed, predicted: parsed.label, model: model}

          {:error, _reason} ->
            %{agreed: agreed, predicted: :unlabelled, model: model_setting}
        end
      end)

    model = results |> Enum.find_value("unknown", &(&1.model != "unknown" && &1.model))
    total = length(results)
    correct = Enum.count(results, &(&1.agreed == &1.predicted))
    acc = if total > 0, do: Float.round(correct * 100.0 / total, 1), else: 0.0

    IO.puts("Model: #{model}")
    IO.puts("Overall accuracy: #{correct}/#{total} (#{acc}%)")
    IO.puts("")
    IO.puts("Per-label metrics:")

    for label <- @labels do
      tp = Enum.count(results, &(&1.agreed == label and &1.predicted == label))
      fp = Enum.count(results, &(&1.agreed != label and &1.predicted == label))
      fn_ = Enum.count(results, &(&1.agreed == label and &1.predicted != label))
      prec = if tp + fp > 0, do: Float.round(tp * 100.0 / (tp + fp), 1), else: 0.0
      rec = if tp + fn_ > 0, do: Float.round(tp * 100.0 / (tp + fn_), 1), else: 0.0
      IO.puts("  #{label}: #{tp}/#{tp + fn_} recall (#{rec}%), precision #{prec}%")
    end

    IO.puts("")
    IO.puts("Confusion matrix (rows = agreed, cols = predicted):")
    IO.puts("            fact  signal  hype  unlabelled")

    for row <- @labels do
      counts =
        Enum.map(@labels ++ [:unlabelled], fn col ->
          results
          |> Enum.count(&(&1.agreed == row and &1.predicted == col))
          |> Integer.to_string()
          |> String.pad_leading(6)
        end)

      IO.puts("  #{String.pad_trailing(Atom.to_string(row), 8)}#{Enum.join(counts, "  ")}")
    end
  end
end

JevScorecard.run(System.argv())
