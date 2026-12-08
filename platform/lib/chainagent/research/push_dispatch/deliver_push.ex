defmodule Chainagent.Research.PushDispatch.DeliverPush do
  @moduledoc """
  AshOban delivery change for `Chainagent.Research.PushDispatch` (`:deliver_push`).

  - `:webhook`: validates public HTTPS via `RegentHttp.Public.valid_url?/1`, signs
    with HMAC-SHA256 `X-Chainagent-Signature` when `signing_secret` is set, and POSTs JSON.
  - `:sms`: sends via Twilio Messages API when `TWILIO_ACCOUNT_SID`,
    `TWILIO_AUTH_TOKEN`, and `TWILIO_FROM_NUMBER` are configured; otherwise marks
    `:preview` cleanly so the exact SMS text is inspectable with zero external keys.
  - `:telegram`: sends via Telegram Bot API when `TELEGRAM_BOT_TOKEN` is configured;
    otherwise marks `:preview` cleanly.
  """

  use Ash.Resource.Change

  alias Ash.Error.Unknown.UnknownError
  alias AshOban.Errors.{CancelJob, SnoozeJob}
  alias Chainagent.Actors.System
  alias Chainagent.Research

  @max_bytes 16_384
  @timeout_ms 10_000
  @longest_pause 3_600
  @system %System{}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      dispatch = changeset.data

      case load_and_deliver(dispatch) do
        {:ok, :sent, status, ref} ->
          mark_subscription_sent(dispatch.subscription_id)

          Ash.Changeset.force_change_attributes(changeset, %{
            status: :sent,
            http_status: status,
            provider_ref: ref,
            error_message: nil,
            sent_at: DateTime.utc_now()
          })

        {:ok, :preview, ref} ->
          mark_subscription_sent(dispatch.subscription_id)

          Ash.Changeset.force_change_attributes(changeset, %{
            status: :preview,
            provider_ref: ref,
            error_message: nil,
            sent_at: DateTime.utc_now()
          })

        {:snooze, seconds} ->
          Ash.Changeset.add_error(changeset, SnoozeJob.exception(snooze_for: seconds))

        {:cancel, reason} ->
          Ash.Changeset.add_error(changeset, CancelJob.exception(reason: reason))

        {:error, status, reason} ->
          Ash.Changeset.add_error(
            changeset,
            UnknownError.exception(
              error: "Push delivery failed (#{status || "network"}): #{reason}"
            )
          )
      end
    end)
  end

  defp load_and_deliver(dispatch) do
    case Research.get_push_subscription(dispatch.subscription_id, actor: @system) do
      {:ok, %{status: :unsubscribed}} ->
        {:cancel, :unsubscribed}

      {:ok, sub} when not is_nil(sub) ->
        deliver_channel(sub, dispatch)

      _ ->
        {:cancel, :subscription_missing}
    end
  end

  defp deliver_channel(%{channel: :webhook} = sub, dispatch) do
    if RegentHttp.Public.valid_url?(sub.destination) do
      body =
        Jason.encode!(
          Map.merge(
            %{
              event: dispatch.event_type,
              dispatch_id: dispatch.id,
              headline: dispatch.headline,
              message: dispatch.message_body,
              channel: "webhook",
              sent_at: DateTime.utc_now() |> DateTime.to_iso8601(),
              site: Chainagent.SiteUrl.base()
            },
            dispatch.payload || %{}
          )
        )

      headers = webhook_headers(dispatch, body, sub.signing_secret)

      case RegentHttp.Public.request(:post, sub.destination,
             body: body,
             headers: headers,
             max_bytes: @max_bytes,
             timeout: @timeout_ms,
             answer: :headers
           ) do
        {:ok, %{status: status}} when status in 200..299 ->
          {:ok, :sent, status, "webhook:#{status}"}

        {:ok, %{status: 429} = resp} ->
          pause(retry_after(resp.headers))

        {:ok, %{status: status}} ->
          {:error, status, "webhook returned HTTP #{status}"}

        {:error, reason} ->
          {:error, nil, to_string(reason)}
      end
    else
      {:cancel, :invalid_webhook_url}
    end
  end

  defp deliver_channel(%{channel: :sms} = sub, dispatch) do
    case twilio_config() do
      {:ok, %{account_sid: sid, auth_token: token, from_number: from}} ->
        url = "https://api.twilio.com/2010-04-01/Accounts/#{sid}/Messages.json"
        auth = Base.encode64("#{sid}:#{token}")

        form_body =
          URI.encode_query(%{
            "To" => sub.destination,
            "From" => from,
            "Body" => dispatch.message_body
          })

        headers = [
          {"authorization", "Basic #{auth}"},
          {"content-type", "application/x-www-form-urlencoded"}
        ]

        case RegentHttp.Public.request(:post, url,
               body: form_body,
               headers: headers,
               max_bytes: @max_bytes,
               timeout: @timeout_ms
             ) do
          {:ok, %{status: status, body: resp_body}} when status in 200..299 ->
            ref = extract_json_field(resp_body, "sid") || "twilio:#{status}"
            {:ok, :sent, status, ref}

          {:ok, %{status: 429} = resp} ->
            pause(retry_after(resp.headers))

          {:ok, %{status: status}} ->
            {:error, status, "Twilio returned HTTP #{status}"}

          {:error, reason} ->
            {:error, nil, to_string(reason)}
        end

      :unconfigured ->
        {:ok, :preview, "sms_outbox_preview"}
    end
  end

  defp deliver_channel(%{channel: :telegram} = sub, dispatch) do
    case telegram_config() do
      {:ok, %{bot_token: token}} ->
        url = "https://api.telegram.org/bot#{token}/sendMessage"

        body =
          Jason.encode!(%{
            chat_id: sub.destination,
            text: dispatch.message_body,
            disable_web_page_preview: true
          })

        headers = [{"content-type", "application/json"}]

        case RegentHttp.Public.request(:post, url,
               body: body,
               headers: headers,
               max_bytes: @max_bytes,
               timeout: @timeout_ms
             ) do
          {:ok, %{status: status}} when status in 200..299 ->
            {:ok, :sent, status, "telegram:#{status}"}

          {:ok, %{status: 429} = resp} ->
            pause(retry_after(resp.headers))

          {:ok, %{status: status}} ->
            {:error, status, "Telegram returned HTTP #{status}"}

          {:error, reason} ->
            {:error, nil, to_string(reason)}
        end

      :unconfigured ->
        {:ok, :preview, "telegram_outbox_preview"}
    end
  end

  defp webhook_headers(dispatch, body, secret) do
    base = [
      {"content-type", "application/json"},
      {"user-agent", "Chainagent-Push (+#{Chainagent.SiteUrl.base()})"},
      {"x-chainagent-event", dispatch.event_type},
      {"webhook-id", dispatch.id}
    ]

    if is_binary(secret) and secret != "" do
      sig = :crypto.mac(:hmac, :sha256, secret, body) |> Base.encode16(case: :lower)
      [{"x-chainagent-signature", "sha256=#{sig}"} | base]
    else
      base
    end
  end

  defp mark_subscription_sent(sub_id) do
    case Research.get_push_subscription(sub_id, actor: @system) do
      {:ok, sub} when not is_nil(sub) ->
        _ = Research.record_push_sent(sub, %{last_sent_at: DateTime.utc_now()}, actor: @system)
        :ok

      _ ->
        :ok
    end
  end

  defp twilio_config do
    cfg = Application.get_env(:chainagent, :twilio, [])
    sid = cfg[:account_sid]
    token = cfg[:auth_token]
    from = cfg[:from_number]

    if is_binary(sid) and sid != "" and is_binary(token) and token != "" and
         is_binary(from) and from != "" do
      {:ok, %{account_sid: sid, auth_token: token, from_number: from}}
    else
      :unconfigured
    end
  end

  defp telegram_config do
    cfg = Application.get_env(:chainagent, :telegram, [])
    token = cfg[:bot_token]

    if is_binary(token) and token != "" do
      {:ok, %{bot_token: token}}
    else
      :unconfigured
    end
  end

  defp extract_json_field(body, field) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{^field => val}} when is_binary(val) -> String.slice(val, 0, 100)
      _ -> nil
    end
  end

  defp extract_json_field(_, _), do: nil

  defp pause(seconds) when seconds <= @longest_pause, do: {:snooze, seconds}
  defp pause(seconds), do: {:error, 429, "provider asked to pause #{seconds}s"}

  defp retry_after(headers) do
    with {_k, value} <- List.keyfind(headers || [], "retry-after", 0),
         {seconds, ""} when seconds > 0 <- Integer.parse(String.trim(value)) do
      seconds
    else
      _ -> 60
    end
  end
end
