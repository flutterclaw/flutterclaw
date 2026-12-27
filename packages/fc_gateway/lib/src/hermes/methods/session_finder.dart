import 'package:fc_runtime/fc_runtime.dart';

/// Longest title a client may give.
const int maxTitle = 200;

/// Null when nothing printable is left or it is too long.
String? cleanTitle(String title) {
  final clean = title
      .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'), '')
      .replaceAll(
        RegExp('[\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff\ufff9-\ufffc]'),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return clean.isEmpty || clean.length > maxTitle ? null : clean;
}

/// Where the session continues that is called [name]: the id of one, or else
/// the title of the latest one that is not archived.
String? titledSession(ClawRuntime runtime, AgentProfile agent, String name) {
  final sessions = runtime.sessions;
  final byId = sessions.find(name);
  if (byId != null && byId.agentId == agent.id) return sessions.resolve(name);
  final wanted = cleanTitle(name)?.toLowerCase();
  if (wanted == null) return null;
  final found = sessions.list(
    SessionQuery(
      agentId: agent.id,
      text: wanted,
      includeHidden: true,
      includeChildren: true,
      limit: 200,
    ),
  );
  for (final session in found.sessions) {
    if (session.title?.toLowerCase() == wanted) {
      return sessions.resolve(session.id);
    }
  }
  return null;
}

/// The latest conversation of a family of terminals. Null when there is none.
String? latestSession(ClawRuntime runtime, AgentProfile agent, String family) {
  final page = runtime.sessions.list(
    SessionQuery(
      agentId: agent.id,
      sources: switch (family) {
        'cli' => const {'cli', 'oneshot'},
        _ => {family},
      },
      minMessages: 1,
      limit: 1,
    ),
  );
  final latest = page.sessions.firstOrNull;
  return latest == null ? null : runtime.sessions.resolve(latest.id);
}
