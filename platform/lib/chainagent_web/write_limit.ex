defmodule ChainagentWeb.WriteLimit do
  @moduledoc """
  The one answer to a write past its writer's allowance (`Chainagent.Limits`):
  429 `too_many_requests` with the seconds left of the allowance in
  `Retry-After`, in the site's error shape. Every route that writes for a person
  answers it, and the hosted tools give the same words with `retry_after`
  (`ChainagentWeb.ToolErrors`).
  """

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  @refusal {429, "Too Many Requests",
            "Wait the number of seconds in Retry-After, then send the request again."}

  @doc "The `{status, message, hint}` of the refusal."
  @spec refusal() :: {429, String.t(), String.t()}
  def refusal, do: @refusal

  @doc """
  The seconds left of the allowance `error` was refused by
  (`Chainagent.Limits.LimitWrites`), or nil when it was refused for another
  reason.
  """
  @spec retry_after(Ash.Error.Invalid.t()) :: pos_integer() | nil
  def retry_after(%Ash.Error.Invalid{errors: errors}),
    do: Enum.find_value(errors, &(&1 |> Map.get(:vars, []) |> Keyword.get(:retry_after)))

  @doc "Answers the refusal, waiting `seconds`."
  @spec refuse(Plug.Conn.t(), non_neg_integer()) :: Plug.Conn.t()
  def refuse(conn, seconds) do
    {status, message, hint} = @refusal

    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> put_status(status)
    |> json(%{error: %{code: "too_many_requests", message: message, hint: hint}})
  end
end
