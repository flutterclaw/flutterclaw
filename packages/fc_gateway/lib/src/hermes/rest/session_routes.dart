import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import '../encode/message_rows.dart';
import '../encode/session_rows.dart';
import '../encode/tool_preview.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/conditional.dart';
import 'views/session_views.dart';

const RestError _noSession = RestError.notFound('Session not found');

/// One session: what it holds, renaming, filing and deleting it.
void addSessionRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/sessions/{id}', (request, args) {
      final session = _find(rest, request, args);
      return HttpReply.json({
        ...sessionRow(rest.runtime, session),
        // Numbers here and truth values in the lists, as Hermes has them.
        'archived': session.isArchived ? 1 : 0,
        'pinned': session.isPinned ? 1 : 0,
        'is_running': session.isRunning,
      });
    })
    ..on('GET', '/api/sessions/{id}/mutation-snapshot', (request, args) {
      rest.agentOfRequest(request);
      final id = args['id']!;
      final session = rest.runtime.sessions.find(id);
      return HttpReply.json({
        'session_id': id,
        'exists': session != null,
        'runtime_revision': session?.revision ?? 0,
        'runtime_generation': session?.generation,
        'project_id': session?.projectId,
      });
    })
    ..on('GET', '/api/sessions/{id}/messages', (request, args) {
      return _messages(rest, request, _find(rest, request, args));
    })
    ..on('GET', '/api/sessions/{id}/messages/{message}', (request, args) {
      final session = _find(rest, request, args);
      final id = int.tryParse(args['message']!);
      final message = id == null
          ? null
          : rest.runtime.sessions.message(session.id, id);
      if (message == null) {
        throw const RestError.notFound('Message not found');
      }
      return HttpReply.json({
        'session_id': session.id,
        'profile': session.agentId,
        'message': storedMessageRow(
          message,
          session.id,
          rest.runtime.models.providers,
          rest.runtime.say,
        ),
      });
    })
    ..on('GET', '/api/sessions/{id}/timeline', (request, args) {
      return _timeline(rest, request, _find(rest, request, args));
    })
    ..on('POST', '/api/sessions/owner-backfill', (request, _) async {
      final body = await RestBody.read(request);
      final agent = rest.agentOfProfile(body.string('profile'));
      // Every session has its agent from the start.
      return HttpReply.json({'ok': true, 'stamped': 0, 'profile': agent.id});
    })
    ..on('PATCH', '/api/sessions/{id}', (request, args) {
      return _change(rest, request, args['id']!);
    })
    ..on('DELETE', '/api/sessions/{id}', (request, args) {
      return _delete(rest, request, args['id']!);
    });
}

/// The session of the path. `profile` narrows it to one agent.
SessionRecord _find(
  RestContext rest,
  GatewayRequest request,
  Map<String, String> args,
) {
  final profile = request.queryText('profile');
  final agentId = profile == null ? null : rest.agentOfProfile(profile).id;
  final session = rest.runtime.sessions.find(args['id']!);
  if (session == null || (agentId != null && session.agentId != agentId)) {
    throw _noSession;
  }
  return session;
}

HttpReply _messages(
  RestContext rest,
  GatewayRequest request,
  SessionRecord found,
) {
  final sessions = rest.runtime.sessions;
  final order = request.query['order'];
  if (order != null && order != 'oldest' && order != 'latest') {
    throw const RestError.badRequest('order must be one of: oldest, latest');
  }
  final given = request.queryIntOrNull('limit', min: 0);
  final offset = request.queryInt('offset', 0, min: 0);
  final preview = request.queryIntOrNull(
    'tool_preview_chars',
    min: 1,
    max: 65536,
  );
  final cursor = request.queryText('before_cursor');
  final before = cursor == null ? null : int.tryParse(cursor);
  if (cursor != null && (before == null || order == 'oldest' || offset > 0)) {
    throw const RestError.badRequest('Invalid before_cursor.');
  }
  // Without a limit or an order the answer is the latest page.
  final isLatest =
      order == 'latest' || before != null || (order == null && given == null);
  final limit = given == null || given > 500 ? 500 : given;
  final resolved = sessions.resolve(found.id);
  final page = sessions.messages(
    resolved,
    MessageQuery(
      limit: limit,
      offset: offset,
      beforeId: before,
      newestFirstPage: isLatest,
      includeCompacted: request.queryBool('include_compacted'),
    ),
  );
  final providers = rest.runtime.models.providers;
  return conditionalJson(request, {
    'session_id': resolved,
    'profile': found.agentId,
    'messages': [
      for (final message in page.messages)
        {
          ...storedMessageRow(message, resolved, providers, rest.runtime.say),
          if (preview != null) ...?toolPreview(message, preview),
        },
    ],
    'pagination': {
      'limit': limit,
      'offset': offset,
      'order': order ?? (isLatest ? 'latest' : 'oldest'),
      'returned': page.messages.length,
      if (isLatest) ...{
        'has_more': page.hasMore,
        'next_cursor': page.hasMore && page.messages.isNotEmpty
            ? '${page.messages.first.id}'
            : null,
      },
    },
  });
}

/// The turns of a session, for the rail Desktop draws next to it.
HttpReply _timeline(
  RestContext rest,
  GatewayRequest request,
  SessionRecord session,
) {
  final limit = request.queryInt('limit', 500, min: 1, max: 500);
  final from = request.queryIntOrNull('after_row_id', min: 0);
  var after = from;
  final entries = <JsonMap>[];
  var total = 0;
  while (true) {
    final page = rest.runtime.sessions.messages(
      session.id,
      MessageQuery(limit: 500, afterId: after, newestFirstPage: false),
    );
    for (final message in page.messages) {
      if (message.role != 'user' || !isShown(message)) continue;
      total++;
      if (entries.length < limit) {
        entries.add({
          'row_id': message.id,
          'preview': _preview(messageText(message)),
          'timestamp': message.at.epochSeconds,
        });
      }
    }
    if (!page.hasMore || page.messages.isEmpty) break;
    after = page.messages.last.id;
  }
  final hasMore = total > entries.length;
  return HttpReply.json({
    'session_id': session.id,
    'profile': session.agentId,
    'entries': entries,
    'pagination': {
      'limit': limit,
      'after_row_id': from,
      'returned': entries.length,
      'total': total,
      'has_more': hasMore,
      'next_cursor': hasMore ? entries.last['row_id'] : null,
    },
  });
}

String _preview(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length <= 120 ? line : '${line.substring(0, 117)}...';
}

/// What Hermes says to an app that is too old to send the identity of a write.
const String _upgradeRequired =
    'client_upgrade_required: this app is out of sync (different versions) '
    'with the Hermes backend; update the app to edit sessions';

/// The identity every change of a session carries, so that a repeated request
/// is applied once and a stale one not at all.
({String requestId, int revision, int? generation}) _identity(
  String? requestId,
  int? revision,
  int? generation,
) {
  if (requestId == null && revision == null && generation == null) {
    throw const RestError(409, _upgradeRequired);
  }
  if (requestId == null || requestId.isEmpty || revision == null) {
    throw const RestError(409, 'mutation_identity_required');
  }
  return (requestId: requestId, revision: revision, generation: generation);
}

Future<HttpReply> _apply(
  RestContext rest,
  GatewayRequest request,
  SessionMutation mutation,
  String operation,
) async {
  try {
    final receipt = await rest.runtime.sessions.mutate(
      mutation,
      by: rest.callerOf(request).principal,
    );
    return HttpReply.json({'ok': true, ...receiptView(receipt, operation)});
  } on RuntimeRefusal catch (refused) {
    // The reason token, which clients match on.
    throw RestError(statusOfRefusal(refused.reason), refused.reason.token);
  }
}

Future<HttpReply> _change(
  RestContext rest,
  GatewayRequest request,
  String id,
) async {
  final body = await RestBody.read(request);
  final profile = body.string('profile') ?? request.queryText('profile');
  if (profile != null) rest.agentOfProfile(profile);
  final identity = _identity(
    body.string('request_id'),
    body.integer('expected_revision'),
    body.integer('expected_generation'),
  );
  final membership = body.has('project_membership')
      ? RestBody(body.map('project_membership') ?? _invalid())
      : null;
  final projectId = membership?.string('project_id');
  return _apply(
    rest,
    request,
    SessionMutation(
      sessionId: id,
      requestId: identity.requestId,
      expectedRevision: identity.revision,
      expectedGeneration: identity.generation,
      change: ChangeListing(
        title: body.string('title'),
        isArchived: body.boolean('archived'),
        isHidden: body.boolean('hidden'),
        isPinned: body.boolean('pinned'),
        isUnread: body.boolean('unread'),
        projectId: projectId,
        detachProject: membership != null && projectId == null,
      ),
    ),
    'sidebar',
  );
}

Never _invalid() => throw const RestError.badRequest('invalid_params');

Future<HttpReply> _delete(
  RestContext rest,
  GatewayRequest request,
  String id,
) async {
  rest.agentOfRequest(request);
  final identity = _identity(
    request.queryText('request_id'),
    request.queryIntOrNull('expected_revision'),
    request.queryIntOrNull('expected_generation'),
  );
  if (rest.runtime.sessions.find(id) == null) {
    // Desktop removes the row at once and would put it back on an error.
    return HttpReply.json(const {'ok': true, 'already_absent': true});
  }
  return _apply(
    rest,
    request,
    SessionMutation(
      sessionId: id,
      requestId: identity.requestId,
      expectedRevision: identity.revision,
      expectedGeneration: identity.generation,
      change: DeleteSession(keepPinned: request.queryBool('keep_pinned')),
    ),
    'delete',
  );
}
