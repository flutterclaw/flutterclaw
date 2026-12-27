import 'package:fc_runtime/fc_runtime.dart';

import '../wire/method_table.dart';

/// The agent a request is about: the one of its session when it names one, and
/// otherwise the one of `profile` or of the connection.
AgentProfile agentOfCall(HermesCall call) {
  if (call.optText('session_id') == null) return call.agent;
  return call.runtime.agents.find(call.session().agentId) ?? call.agent;
}

/// The words clients use for yes and no. Null for anything else.
bool? wordFlag(Object? value) => switch (value) {
  final bool flag => flag,
  1 => true,
  0 => false,
  final String word => switch (word.trim().toLowerCase()) {
    '1' || 'on' || 'true' || 'yes' => true,
    '0' || 'off' || 'false' || 'no' => false,
    _ => null,
  },
  _ => null,
};
