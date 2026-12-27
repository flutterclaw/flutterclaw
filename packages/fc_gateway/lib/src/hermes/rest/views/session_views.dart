import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';
import '../../encode/session_rows.dart';

/// Sources of the sessions that come from messaging channels.
const Set<String> messagingSources = {
  'telegram',
  'discord',
  'slack',
  'signal',
  'whatsapp',
  'whatsapp_cloud',
};

/// A row of `GET /api/sessions/search`.
JsonMap searchRow(ClawRuntime runtime, SearchHit hit) {
  final session = hit.session;
  final row = sessionRow(runtime, session);
  return {
    'session_id': session.id,
    'lineage_root': session.rootId ?? session.id,
    for (final key in const [
      'profile',
      'is_default_profile',
      'id',
      'source',
      'model',
      'title',
      'started_at',
      'ended_at',
      'last_active',
      'is_active',
      'message_count',
      'tool_call_count',
      'input_tokens',
      'output_tokens',
      'preview',
      'parent_session_id',
      'archived',
    ])
      key: row[key],
    'snippet': hit.snippet,
    'role': hit.role,
    'session_started': session.startedAt.epochSeconds,
  };
}

/// What a change of a session did, in the words of the session authority.
JsonMap receiptView(MutationReceipt receipt, String operation) => {
  'session_id': receipt.sessionId,
  'revision': receipt.revision,
  'execution_generation': receipt.generation,
  'operation': operation,
  if (receipt.change case final ChangeListing change) ...{
    'title': ?change.title,
    'archived': ?change.isArchived,
    'hidden': ?change.isHidden,
    'pinned': ?change.isPinned,
    'unread': ?change.isUnread,
  },
  if (receipt.deletedIds.isNotEmpty) 'deleted_ids': receipt.deletedIds,
};

/// The name of the agent that every row of a list is filed under.
String rowProfile(ClawRuntime runtime, SessionRecord session) =>
    profileNameOf(runtime, session.agentId);
