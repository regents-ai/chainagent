defmodule Chainagent.Research do
  @moduledoc """
  Chains of cause and effect a person or their paired agents build from shared
  sources. Unrelated to `Chainagent.ChainHead` and its neighbours, which read a
  blockchain.

  - A **Source** (`Chainagent.Research.Source`) is one normalised http(s) link,
    shared by the whole site, whose page the site reads once.
  - A **Chain** (`Chainagent.Research.Chain`) argues for one sentence, its claim.
    It starts private; its owner publishes it.
  - A **Node** (`Chainagent.Research.Node`) is evidence (citing sources through
    `Chainagent.Research.Citation`), a point the author makes, a reference to
    another chain pinned at that chain's revision, or a Series: a market's price
    followed from a start day.
  - A **Link** (`Chainagent.Research.Link`) joins two nodes of one chain:
    `led_to`, `supports`, `contradicts`, `related` or `bears_on` (a Series to a
    point).
  - A **Revision** (`Chainagent.Research.Revision`) records each accepted change.
  - An **Attachment** (`Chainagent.Research.Attachment`) puts one public chain
    beside another, with its owner's stance on the other's claim as it stood
    then. It changes neither chain; the other chain's owner may hide it from
    their chain's default view.
  - A **Keep** (`Chainagent.Research.Keep`) is a Lake item a person's agent kept
    for one of their chains, or loose, with a private reason; the person
    approves, moves or removes it on Yours.
  - A **LabelAnswer** (`Chainagent.Research.LabelAnswer`) is one answer Jev was
    billed for about a Lake item, with what it cost; only the admins read it.
  - A **LakeChange** (`Chainagent.Research.LakeChange`) is one entry of the
    change stream an agent sweeps: items brought, labels given and its person's
    steering, in commit order.

  The rules every change keeps:

  1. **One revision per change.** Every change to a chain or its content names the
     `expected_revision` it was made against. The chain's row is moved on by one
     inside the change's own transaction, only when it is still at that revision
     (`Chainagent.Research.Changes.TakeTurn`); otherwise the change fails with
     `Chainagent.Research.Conflict` and nothing is written. That row stays locked
     until the change commits, so the changes to one chain happen one at a time
     and each rule below is checked against the chain as it is. The same
     transaction writes the `Revision`, with a snapshot of the chain after the
     change. A new chain is revision 0, recorded the same way.
  2. **Only the owner writes,** in person or through an agent they paired. Anyone,
     signed in or not, reads a public chain and everything in it; only the owner
     and their paired agents read a private one. A source is public while it is
     in the Lake (`Source` `in_lake`); one cited only on private chains or kept
     only in keeps is read by its owner alone. A keep is always its owner's
     alone. A reference to a chain grants nothing: the referenced chain is read
     under its own rules.
  3. **Links keep time.** A `led_to` link never points from a later date to an
     earlier one and `led_to` links never form a loop. References between chains
     never form a loop either.
  4. **Publishing** needs every point held up by a `supports` link from evidence or
     a chain, and every referenced chain to be public.

  An agent reads and changes chains through the same rules on every surface: the
  generic actions `Chainagent.Research.AgentRead` and
  `Chainagent.Research.AgentChange` run, which are also hosted agent tools
  (`tools`). Each change an agent sends carries an `operation_id`, spent once.
  """

  use Ash.Domain, otp_app: :chainagent, extensions: [AshAi, AshPhoenix]

  alias Chainagent.ToolDescriptions

  alias Chainagent.Research.{
    AgentHeartbeat,
    AlertDelivery,
    AlertRule,
    Attachment,
    Chain,
    Citation,
    FeedEntry,
    Follow,
    Forecast,
    Keep,
    LabelAnswer,
    LakeChange,
    LibraryNode,
    Link,
    Market,
    MarketPrice,
    Node,
    PrivateInput,
    PushDispatch,
    PushSubscription,
    Resolution,
    Revision,
    SignalTool,
    Source,
    Stream,
    StreamLead,
    SweepRun,
    UserFeed,
    UserFeedItem,
    WatchlistItem
  }

  # The forms the pages add with name the chain or node they add to, as their
  # code interfaces do.
  forms do
    form(:add_node, args: [:chain_id])
    form(:add_link, args: [:chain_id])
    form(:add_citation, args: [:node_id])
    form(:attach_chain, args: [:target_chain_id])
  end

  resources do
    resource Source do
      define :find_or_create_source, action: :find_or_create
      define :get_source, action: :read, get_by: [:id], not_found_error?: false
      define :list_sources, action: :listed, args: [:ids]
      define :get_source_by_url, action: :read, get_by: [:url], not_found_error?: false
      define :find_source_by_link, action: :find_by_link
      define :retry_source, action: :retry
      define :read_source, action: :read_source
      define :agent_retry_source, action: :agent_retry
      define :collect_source, action: :collect
      define :take_label_question, action: :take_question
      define :list_lake, action: :lake, args: [:since, :until]
      define :list_lake_days, action: :lake_days, args: [:from, :to]
      define :list_feed, action: :feed, args: [:since, :until]
      define :read_lake, action: :read_lake
      define :read_feed, action: :read_feed
      define :bring_link, action: :bring
      define :agent_bring_link, action: :agent_bring
      define :note_market_move, action: :market_move
      define :list_market_moves, action: :market_moves, args: [:market_id]
      define :refresh_market_source, action: :refresh_market_snapshot
    end

    resource Keep do
      define :get_keep, action: :read, get_by: [:id], not_found_error?: false
      define :list_keeps_in_slice, action: :in_slice, args: [:since, :until]
      define :list_my_keeps, action: :mine
      define :keep_item, action: :keep
      define :place_keep, action: :place
      define :keep_found, action: :keep_found
      define :review_keep, action: :review, args: [:state]
      define :remove_keep, action: :remove
      define :move_keep, action: :move, args: [:chain_id, :bearing]
      define :set_keep_bearing, action: :set_bearing, args: [:bearing]
      define :list_bearings, action: :bearing_on, args: [:chain_id, :bearing]
      define :agent_keep, action: :agent_keep
      define :agent_keep_and_place, action: :agent_keep_and_place
      define :agent_keep_found, action: :agent_keep_found
      define :agent_place_keep, action: :agent_place
      define :my_keeps, action: :my_keeps
      define :chain_bearings, action: :chain_bearings
    end

    resource Forecast do
      define :record_forecast, action: :record
      define :list_forecasts, action: :history, args: [:ids]
    end

    resource Resolution do
      define :resolve_question, action: :resolve
      define :list_resolutions, action: :results, args: [:ids]
    end

    resource LabelAnswer do
      define :record_label_answer, action: :record
    end

    resource LakeChange do
      define :sweep_lake_changes, action: :sweep
      define :lake_changes, action: :changes
    end

    resource Stream do
      define :list_streams, action: :by_name
      define :get_stream, action: :read, get_by: [:id]
      define :add_stream, action: :add
      define :pause_stream, action: :pause
      define :resume_stream, action: :resume
      define :remove_stream, action: :remove
    end

    resource UserFeed do
      define :list_my_user_feeds, action: :mine
      define :get_user_feed, action: :read, get_by: [:id], not_found_error?: false
      define :add_user_feed, action: :add
      define :set_user_feed_visibility, action: :set_visibility, args: [:visibility]
      define :shape_user_feed, action: :shape
      define :pause_user_feed, action: :pause
      define :resume_user_feed, action: :resume
      define :remove_user_feed, action: :remove
      define :collect_user_feed, action: :collect
    end

    resource UserFeedItem do
      define :list_my_user_feed_items, action: :mine
      define :record_user_feed_item, action: :record
    end

    resource StreamLead do
      define :list_open_stream_leads, action: :open
      define :get_stream_lead, action: :read, get_by: [:id], not_found_error?: false
      define :note_stream_lead, action: :note_site
      define :bump_stream_lead, action: :bump
      define :mark_stream_lead_saved, action: :mark_saved
      define :skip_stream_lead, action: :skip
      define :reopen_stream_lead, action: :reopen
    end

    resource Market do
      define :list_markets, action: :listed
      define :get_market, action: :read, get_by: [:id], not_found_error?: false
      define :get_listed_market, action: :listed, get_by: [:id], not_found_error?: false
      define :add_market, action: :add
      define :bring_market, action: :bring
      define :collect_market, action: :collect
      define :pause_market, action: :pause
      define :resume_market, action: :resume
      define :remove_market, action: :remove
      define :read_markets, action: :read_markets
      define :read_market, action: :read_market
    end

    resource MarketPrice do
      define :record_market_prices, action: :record
      define :list_market_prices, action: :between, args: [:market_id, :since, :until]
      define :market_price_as_of, action: :as_of, args: [:market_id, :at], not_found_error?: false
    end

    resource Chain do
      define :create_chain, action: :create
      define :edit_chain, action: :edit
      define :publish_chain, action: :publish
      define :unpublish_chain, action: :unpublish
      define :mark_chain_public_good, action: :mark_public_good
      define :get_chain, action: :read, get_by: [:id], not_found_error?: false
      define :get_chain_for_display, action: :display, args: [:id], not_found_error?: false
      define :list_chains_by_owner, action: :by_owner, args: [:owner_id]
      define :list_public_chains, action: :public
      define :list_public_chains_citing, action: :citing_source, args: [:source_id]
      define :list_public_chains_citing_prefix, action: :citing_url_prefix, args: [:prefix]
      define :list_private_chains_citing, action: :private_citing_source, args: [:source_id]
      define :list_public_chains_listed, action: :public_listed, args: [:ids]
      define :list_attachable_chains, action: :attachable, args: [:target_id]
      define :list_chains_tied_to_market, action: :tied_to_market, args: [:market_id]
      define :tie_chain, action: :tie
      define :untie_chain, action: :untie
      define_calculation :chain_spine, calculation: :spine, args: [:_record]
      define :public_chains, action: :public_chains
      define :my_chains, action: :my_chains
      define :read_chain, action: :read_chain
      define :agent_create_chain, action: :agent_create
      define :agent_edit_chain, action: :agent_edit
      define :agent_publish_chain, action: :agent_publish
      define :agent_tie_market, action: :agent_tie_market
      define :agent_untie_market, action: :agent_untie_market
      define :agent_unpublish_chain, action: :agent_unpublish
      define :look_up, action: :look_up, args: [:chain_id, :words]
      define :agent_look_up, action: :agent_look_up
    end

    resource Node do
      define :add_node, action: :add, args: [:chain_id]
      define :add_found_series, action: :add_found_series, args: [:chain_id]
      define :edit_node, action: :edit
      define :remove_node, action: :remove
      define :get_node, action: :read, get_by: [:id], not_found_error?: false
      define :agent_add_evidence, action: :agent_add_evidence
      define :agent_add_point, action: :agent_add_point
      define :agent_add_reference, action: :agent_add_reference
      define :agent_add_series, action: :agent_add_series
      define :agent_add_found_series, action: :agent_add_found_series
      define :agent_edit_node, action: :agent_edit_node
      define :agent_remove_node, action: :agent_remove_node
    end

    resource Citation do
      define :add_citation, action: :add, args: [:node_id]
      define :remove_citation, action: :remove
      define :get_citation, action: :read, get_by: [:id], not_found_error?: false
      define :agent_add_source, action: :agent_add_source
      define :agent_remove_source, action: :agent_remove_source
    end

    resource Link do
      define :add_link, action: :add, args: [:chain_id]
      define :remove_link, action: :remove
      define :get_link, action: :read, get_by: [:id], not_found_error?: false
      define :agent_add_link, action: :agent_add_link
      define :agent_remove_link, action: :agent_remove_link
    end

    resource Attachment do
      define :attach_chain, action: :attach, args: [:target_chain_id]
      define :set_attachment_stance, action: :set_stance
      define :detach_chain, action: :detach
      define :confirm_attachment, action: :confirm
      define :hide_attachment, action: :hide
      define :unhide_attachment, action: :unhide
      define :get_attachment, action: :read, get_by: [:id], not_found_error?: false
      define :list_chain_attachments, action: :on_target, args: [:target_chain_id]
      define :list_attached_to, action: :from_chain, args: [:attached_chain_id]
      define :list_my_attachments, action: :mine
      define :chain_attachments, action: :chain_attachments
      define :chain_attached_to, action: :chain_attached_to
      define :my_attachments, action: :my_attachments
      define :agent_attach, action: :agent_attach
      define :agent_set_stance, action: :agent_set_stance
      define :agent_detach, action: :agent_detach
      define :agent_confirm_stance, action: :agent_confirm_stance
      define :agent_hide_attachment, action: :agent_hide_attachment
      define :agent_unhide_attachment, action: :agent_unhide_attachment
    end

    resource Revision do
      define :list_revisions, action: :for_chain, args: [:chain_id]
      define :get_revision, action: :read, get_by: [:chain_id, :number], not_found_error?: false
      define :chain_revisions, action: :chain_revisions
    end

    resource Follow do
      define :list_my_follows, action: :mine
      define :list_my_follows_all, action: :mine_all
      define :get_follow, action: :read, get_by: [:id], not_found_error?: false
      define :follow_person, action: :follow_person
      define :follow_chain, action: :follow_chain
      define :unfollow, action: :unfollow
      define :my_follows, action: :my_follows
      define :agent_follow, action: :agent_follow
      define :agent_unfollow, action: :agent_unfollow
    end

    resource FeedEntry do
      define :list_feed_stream, action: :stream
      define :read_activity, action: :read_activity
      define :read_following_activity, action: :read_following_activity
    end

    resource PrivateInput do
      define :list_my_private_inputs, action: :read
      define :list_private_inputs, action: :mine, args: [:chain_id]
      define :add_private_input, action: :add
      define :edit_private_input, action: :edit
      define :remove_private_input, action: :remove
    end

    resource LibraryNode do
      define :list_my_library_nodes, action: :mine
      define :get_library_node, action: :read, get_by: [:id], not_found_error?: false
      define :save_library_node, action: :save
      define :remove_library_node, action: :remove
    end

    resource SweepRun do
      define :latest_sweep_run, action: :latest, not_found_error?: false
      define :recent_sweep_runs, action: :recent
      define :start_sweep_run, action: :start
      define :checkpoint_sweep_run, action: :checkpoint_progress
      define :complete_sweep_run, action: :complete
      define :fail_sweep_run, action: :fail
    end

    resource WatchlistItem do
      define :list_my_watchlist, action: :mine
      define :get_watchlist_item, action: :read, get_by: [:id], not_found_error?: false
      define :add_watchlist_item, action: :add
      define :sync_watchlist_item, action: :sync_add
      define :remove_watchlist_item, action: :remove
    end

    resource AlertRule do
      define :list_my_alert_rules, action: :mine
      define :list_active_alert_rules, action: :active
      define :get_alert_rule, action: :read, get_by: [:id], not_found_error?: false
      define :create_alert_rule, action: :create
      define :toggle_alert_rule, action: :toggle
      define :record_alert_trigger, action: :record_trigger
      define :record_alert_delivery_status, action: :record_delivery_status
      define :remove_alert_rule, action: :remove
    end

    resource AlertDelivery do
      define :list_my_alert_deliveries, action: :mine
      define :record_alert_delivery, action: :record
    end

    resource PushSubscription do
      define :list_my_push_subscriptions, action: :mine
      define :list_active_push_subscriptions, action: :active
      define :get_push_subscription, action: :read, get_by: [:id], not_found_error?: false

      define :get_push_subscription_by_token,
        action: :by_unsubscribe_token,
        args: [:token],
        not_found_error?: false

      define :get_push_subscription_by_hash,
        action: :by_destination_hash,
        args: [:hash],
        not_found_error?: false

      define :create_push_subscription, action: :subscribe
      define :reactivate_push_subscription, action: :reactivate
      define :verify_push_subscription, action: :verify
      define :set_push_subscription_status, action: :set_status
      define :record_push_sent, action: :record_sent
      define :remove_push_subscription, action: :remove
    end

    resource PushDispatch do
      define :list_my_push_dispatches, action: :mine
      define :list_subscription_dispatches, action: :for_subscription, args: [:subscription_id]
      define :record_push_dispatch, action: :record
    end

    resource AgentHeartbeat do
      define :list_my_agent_heartbeats, action: :mine

      define :get_agent_heartbeat,
        action: :by_agent_id,
        args: [:agent_id],
        not_found_error?: false

      define :record_agent_heartbeat, action: :checkin
    end

    resource SignalTool
  end

  mcp_resources do
    mcp_resource :published_chains, "chainagent://research/chains", Chain, :public_chains do
      title("Published research chains")

      description "The first page of public research chains, most recently published first. Use chains_list to follow its pagination cursor."

      mime_type("application/json")
      contents(&__MODULE__.research_content/2)
    end

    mcp_resource :current_lake, "chainagent://research/lake", Source, :read_lake do
      title("Current public evidence")

      description "The current UTC hour in the Input Lake, with source items, label counts and a pagination cursor. Use lake_list for other hours or filters."

      mime_type("application/json")
      contents(&__MODULE__.research_content/2)
    end
  end

  @doc false
  def research_content(result, _context),
    do: AshAi.McpResource.Contents.text(Jason.encode!(result))

  # The hosted agent tools: each runs the same action as its HTTP route, its
  # browser tool and its regents-cli command, and is named after them
  # (`ChainagentWeb.Capabilities` checks both), with its browser tool's words
  # (`Chainagent.ToolDescriptions`). Every change answers
  # `%{outcome, chain_id, revision, id}` (`AgentChange`).
  tools do
    for {name, resource, action} <- [
          {:chains_list, Chain, :public_chains},
          {:chains_mine, Chain, :my_chains},
          {:chains_get, Chain, :read_chain},
          {:chains_bearings, Keep, :chain_bearings},
          {:chains_look_up, Chain, :agent_look_up},
          {:chains_revisions, Revision, :chain_revisions},
          {:lake_list, Source, :read_lake},
          {:lake_feed, Source, :read_feed},
          {:stream_list, FeedEntry, :read_activity},
          {:stream_following, FeedEntry, :read_following_activity},
          {:stream_daily_signals, SignalTool, :stream_daily_signals},
          {:stream_heartbeat, SignalTool, :stream_heartbeat},
          {:stream_heartbeat_checkin, SignalTool, :stream_heartbeat_checkin},
          {:chains_route_signal, SignalTool, :chains_route_signal},
          {:markets_live, SignalTool, :markets_live},
          {:lake_watchlist_mine, SignalTool, :lake_watchlist_mine},
          {:lake_watchlist_add, SignalTool, :lake_watchlist_add},
          {:markets_alerts_mine, SignalTool, :markets_alerts_mine},
          {:markets_alerts_create, SignalTool, :markets_alerts_create},
          {:markets_push_subscribe, SignalTool, :markets_push_subscribe},
          {:markets_push_mine, SignalTool, :markets_push_mine},
          {:follows_mine, Follow, :my_follows},
          {:follows_add, Follow, :agent_follow},
          {:follows_remove, Follow, :agent_unfollow},
          {:lake_changes, LakeChange, :changes},
          {:lake_bring, Source, :agent_bring},
          {:sources_find, Source, :find_by_link},
          {:sources_get, Source, :read_source},
          {:sources_retry, Source, :agent_retry},
          {:markets_list, Market, :read_markets},
          {:markets_get, Market, :read_market},
          {:keeps_keep, Keep, :agent_keep},
          {:keeps_keep_and_place, Keep, :agent_keep_and_place},
          {:chains_keep_found, Keep, :agent_keep_found},
          {:keeps_place, Keep, :agent_place},
          {:keeps_mine, Keep, :my_keeps},
          {:chains_create, Chain, :agent_create},
          {:chains_edit, Chain, :agent_edit},
          {:chains_tie_market, Chain, :agent_tie_market},
          {:chains_untie_market, Chain, :agent_untie_market},
          {:chains_publish, Chain, :agent_publish},
          {:chains_unpublish, Chain, :agent_unpublish},
          {:chains_add_evidence, Node, :agent_add_evidence},
          {:chains_add_point, Node, :agent_add_point},
          {:chains_add_reference, Node, :agent_add_reference},
          {:chains_add_series, Node, :agent_add_series},
          {:chains_add_found_series, Node, :agent_add_found_series},
          {:chains_edit_node, Node, :agent_edit_node},
          {:chains_remove_node, Node, :agent_remove_node},
          {:chains_add_source, Citation, :agent_add_source},
          {:chains_remove_source, Citation, :agent_remove_source},
          {:chains_add_link, Link, :agent_add_link},
          {:chains_remove_link, Link, :agent_remove_link},
          {:chains_attachments, Attachment, :chain_attachments},
          {:chains_attached_to, Attachment, :chain_attached_to},
          {:chains_my_attachments, Attachment, :my_attachments},
          {:chains_attach, Attachment, :agent_attach},
          {:chains_set_stance, Attachment, :agent_set_stance},
          {:chains_detach, Attachment, :agent_detach},
          {:chains_confirm_stance, Attachment, :agent_confirm_stance},
          {:chains_hide_attachment, Attachment, :agent_hide_attachment},
          {:chains_unhide_attachment, Attachment, :agent_unhide_attachment}
        ] do
      tool name, resource, action do
        description ToolDescriptions.hosted(name)

        if name in [
             :chains_list,
             :lake_list,
             :sources_find,
             :sources_get,
             :stream_daily_signals,
             :stream_heartbeat,
             :markets_live
           ] do
          annotations(
            read_only_hint: true,
            destructive_hint: false,
            idempotent_hint: true,
            open_world_hint: false
          )

          output_schema?(true)
        end
      end
    end
  end
end
