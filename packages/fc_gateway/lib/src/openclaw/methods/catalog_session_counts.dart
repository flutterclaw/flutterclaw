import 'package:fc_runtime/fc_runtime.dart';

/// How many conversations there are, of one agent or of all.
int sessionCount(ClawRuntime runtime, {String? agentId}) =>
    runtime.sessions.list(SessionQuery(agentId: agentId, limit: 1)).total;
