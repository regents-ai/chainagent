defmodule Chainagent.Agents.PairedAccount do
  @moduledoc """
  How the shared agent requests (`RegentAgents.HTTP`) name the person an agent is
  paired with: an agent's check-in (`GET /api/agents/v1/me`) names their account
  here, including its verified wallet fields, and the SIWA service's pairing read
  (`POST /api/agents/v1/pairing`) names them by their profile code. The check-in
  callback runs after the shared signed check-in; it is not a passive identity
  probe.
  """

  alias Chainagent.Accounts
  alias Chainagent.Accounts.VerifiedSession
  alias Chainagent.Actors.System

  # Nil until the person first signs in here, and after a sign-in with no linked
  # wallet, as for the agent's signed requests (`ChainagentWeb.Plugs.AgentWallet`);
  # the check-in then asks for that sign-in.
  def account(privy_user_id) do
    {:ok, account} = Accounts.get_by_privy_did(privy_user_id, actor: %System{})

    if VerifiedSession.current?(account) do
      %{
        display_name: account.display_name,
        ens_name: account.ens_name,
        wallet_address: account.wallet_address,
        wallet_addresses: account.wallet_addresses
      }
    end
  end

  @doc """
  The person's profile code: the ID of their shared Regent profile
  (`RegentIdentity.profile_id/2`), which a hello card names as its `person`. Nil
  until they have a profile, which their first sign-in with a wallet makes; the
  pairing read then answers `person_has_no_profile`. A profile that can't be read
  raises, so the SIWA service hears the site failed, never that the agent is not
  paired.
  """
  @spec person(String.t()) :: String.t() | nil
  def person(privy_user_id) do
    app_id = :chainagent |> Application.fetch_env!(:privy) |> Keyword.fetch!(:app_id)
    {:ok, profile_id} = RegentIdentity.profile_id(app_id, privy_user_id)
    profile_id
  end
end
