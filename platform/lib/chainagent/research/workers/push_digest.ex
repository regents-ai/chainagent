defmodule Chainagent.Research.Workers.PushDigest do
  @moduledoc """
  Periodic Oban worker (`0 */2 * * *`) that fans out scheduled 2-hour and daily
  SMS, Telegram, and HTTPS webhook signal digests to active `PushSubscription`s.
  """

  use Oban.Worker, queue: :default, max_attempts: 2

  alias Chainagent.Research.PushDispatcher

  @impl Oban.Worker
  def perform(_job) do
    _ = PushDispatcher.fanout_scheduled_digests()
    :ok
  end
end
