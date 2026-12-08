defmodule Chainagent.Research.AlertDelivery.DeliverWebhook do
  @moduledoc """
  SSRF-safe outbound webhook delivery for `Chainagent.Research.AlertDelivery`
  (`:deliver_webhook`), sending signed JSON over `RegentHttp.Public.request(:post, ...)`.
  """

  use Ash.Resource.Change

  alias Ash.Error.Unknown.UnknownError
  alias AshOban.Errors.{CancelJob, SnoozeJob}
  alias Chainagent.Actors.System
  alias Chainagent.Research

  @max_bytes 16_384
  @timeout_ms 10_000
  @longest_pause 3_600

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      delivery = changeset.data

      case deliver(delivery) do
        {:ok, status} ->
          update_rule_status(delivery.rule_id, :sent)

          Ash.Changeset.force_change_attributes(changeset, %{
            delivery_status: :sent,
            http_status: status,
            error_message: nil,
            delivered_at: DateTime.utc_now()
          })

        {:snooze, seconds} ->
          Ash.Changeset.add_error(changeset, SnoozeJob.exception(snooze_for: seconds))

        {:cancel, reason} ->
          update_rule_status(delivery.rule_id, :in_app)
          Ash.Changeset.add_error(changeset, CancelJob.exception(reason: reason))

        {:error, status, reason} ->
          Ash.Changeset.add_error(
            changeset,
            UnknownError.exception(
              error: "Alert webhook failed (#{status || "network"}): #{reason}"
            )
          )
      end
    end)
  end

  defp deliver(%{webhook_url: url}) when url in [nil, ""], do: {:cancel, :no_webhook_url}

  defp deliver(delivery) do
    if RegentHttp.Public.valid_url?(delivery.webhook_url) do
      body = Jason.encode!(delivery.payload || %{})
      secret = rule_signing_secret(delivery.rule_id)
      headers = build_headers(delivery, body, secret)

      case RegentHttp.Public.request(:post, delivery.webhook_url,
             body: body,
             headers: headers,
             max_bytes: @max_bytes,
             timeout: @timeout_ms,
             answer: :headers
           ) do
        {:ok, %{status: status}} when status in 200..299 ->
          {:ok, status}

        {:ok, %{status: 429} = resp} ->
          pause(retry_after(resp.headers))

        {:ok, %{status: status}} ->
          {:error, status, "endpoint returned HTTP #{status}"}

        {:error, reason} ->
          {:error, nil, to_string(reason)}
      end
    else
      {:cancel, :invalid_webhook_url}
    end
  end

  defp build_headers(delivery, body, secret) do
    base = [
      {"content-type", "application/json"},
      {"user-agent", "Chainagent-Alerts (+#{Chainagent.SiteUrl.base()})"},
      {"x-chainagent-event", delivery.event_type},
      {"webhook-id", delivery.id}
    ]

    if is_binary(secret) and secret != "" do
      sig = :crypto.mac(:hmac, :sha256, secret, body) |> Base.encode16(case: :lower)
      [{"x-chainagent-signature", "sha256=#{sig}"} | base]
    else
      base
    end
  end

  defp rule_signing_secret(rule_id) do
    case Research.get_alert_rule(rule_id, actor: %System{}) do
      {:ok, %{signing_secret: secret}} -> secret
      _ -> nil
    end
  end

  defp update_rule_status(rule_id, status) do
    case Research.get_alert_rule(rule_id, actor: %System{}) do
      {:ok, rule} when not is_nil(rule) ->
        _ =
          Research.record_alert_delivery_status(rule, %{last_delivery_status: status},
            actor: %System{}
          )

        :ok

      _ ->
        :ok
    end
  end

  defp pause(seconds) when seconds <= @longest_pause, do: {:snooze, seconds}
  defp pause(seconds), do: {:error, 429, "endpoint asked to pause #{seconds}s"}

  defp retry_after(headers) do
    with {_k, value} <- List.keyfind(headers || [], "retry-after", 0),
         {seconds, ""} when seconds > 0 <- Integer.parse(String.trim(value)) do
      seconds
    else
      _ -> 60
    end
  end
end
