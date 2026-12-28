# rev_client_chat (fc_client: timeline, hermes/chat, openclaw chat; additions of ours in fc_gateway hermes / fc_runtime)
- Rows carry `turn_id`, `is_error`, `row_kind`; `message.start` carries `user_row_id`; `approval.settled`/`clarify.settled` carry `reason`, `choice`, `answered_by`; the snapshot of a running turn carries `turn_id`. All ours, additive.
- A stopped turn without words stores a hidden row (`finish_reason: interrupted`), as Hermes does behind a tool.
- Working on: random histories with compaction, then tests in fc_gateway/fc_runtime, docs, tool result size.
