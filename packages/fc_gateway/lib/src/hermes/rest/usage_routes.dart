import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'rest_context.dart';
import 'rest_input.dart';
import 'views/usage_view.dart';

/// At most this many sessions are counted for one answer.
const int _maxSessions = 2000;

/// `/api/analytics/usage`: tokens and estimated costs.
void addUsageRoutes(RestContext rest) {
  rest.on('GET', '/api/analytics/usage', (request, _) {
    final days = request.queryInt('days', 30, min: 1, max: 3650);
    final profile = request.queryText('profile');
    final agentId = profile == null || profile == 'all'
        ? null
        : rest.agentOfProfile(profile).id;
    final since = rest.gateway.clock.now().subtract(Duration(days: days));
    return HttpReply.json(
      usageAnalytics(
        rest.runtime.usage.daily(since: since, agentId: agentId),
        _startedSince(rest.runtime, since, agentId),
        days: days,
        dayOf: _localDay,
      ),
    );
  });
}

/// The calendar day on the phone, as the usage ledger writes it.
String _localDay(DateTime time) =>
    time.toLocal().toIso8601String().substring(0, 10);

List<SessionRecord> _startedSince(
  ClawRuntime runtime,
  DateTime since,
  String? agentId,
) {
  final found = <SessionRecord>[];
  for (var offset = 0; offset < _maxSessions; offset += 200) {
    final page = runtime.sessions.list(
      SessionQuery(
        agentId: agentId,
        archived: null,
        includeHidden: true,
        order: SessionOrder.created,
        limit: 200,
        offset: offset,
      ),
    );
    found.addAll(page.sessions.where((s) => !s.startedAt.isBefore(since)));
    if (page.sessions.length < 200 ||
        page.sessions.last.startedAt.isBefore(since)) {
      break;
    }
  }
  return found;
}
