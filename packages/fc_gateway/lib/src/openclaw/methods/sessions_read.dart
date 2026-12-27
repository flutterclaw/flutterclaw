import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../encode/messages.dart';
import '../encode/prompts.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/run_relay.dart';
import '../wire/session_book.dart';
import '../wire/session_keys.dart';
import 'chat_history.dart';
import 'method_table.dart';

/// Adds the methods that show conversations or listen to them.
void registerSessionReads(MethodTable table, OpenClawHub hub) {
  final sessions = _SessionReads(hub);
  const scope = Scope.sessionsRead;
  table
    ..add('sessions.list', sessions.list, scope: scope)
    ..add('sessions.subscribe', sessions.subscribe, scope: scope)
    ..add('sessions.messages.subscribe', sessions.open, scope: scope)
    ..add('sessions.messages.unsubscribe', sessions.leave, scope: scope)
    ..add('sessions.preview', sessions.preview, scope: scope)
    ..add('sessions.describe', sessions.describe, scope: scope)
    ..add('sessions.search', sessions.search, scope: scope)
    ..add('sessions.groups.list', sessions.groups, scope: scope)
    ..add(
      'sessions.resolve',
      sessions.resolve,
      scope: scope,
      isAdvertised: false,
    )
    // The Control UI asks for these beside every chat, whether they are
    // advertised or not, and repeats what is unknown. The phone has none.
    ..add(
      'artifacts.list',
      (call) => const {'artifacts': <Object?>[]},
      scope: Scope.read,
      isAdvertised: false,
    )
    ..add(
      'progressCard.get',
      (call) => const {'card': null},
      scope: Scope.read,
      isAdvertised: false,
    )
    ..add(
      'sessions.processes.list',
      sessions.processes,
      scope: Scope.read,
      isAdvertised: false,
    )
    ..announceEvents(const ['session.message', 'sessions.changed']);
}

final class _SessionReads {
  const _SessionReads(this._hub);

  final OpenClawHub _hub;

  static const int _defaultLimit = 100;
  static const int _maxLimit = 1000;

  RunRelay get _relay => _hub.relay;

  ClawRuntime get _runtime => _hub.context.runtime;

  SessionTarget _target(Params params, {String field = 'key'}) => _relay.book
      .target(params.requireStr(field), agentId: params.str('agentId', min: 1));

  // ---------------------------------------------------------------------------
  // Lists

  JsonMap list(MethodCall call) {
    final params = call.params;
    final limit = min(
      params.integer('limit', min: 1) ?? _defaultLimit,
      _maxLimit,
    );
    final offset = params.integer('offset', min: 0) ?? 0;
    final agentId = agentFilter(_runtime, params.str('agentId', min: 1));
    final filter = _filterOf(params);
    final query = _queryOf(params, agentId: agentId);
    final List<SessionRecord> page;
    final int total;
    if (filter == null) {
      final found = _runtime.sessions.list(query(limit, offset));
      page = found.sessions;
      total = found.total;
    } else {
      // What the store cannot filter by; only recent ones are looked at.
      final all = [
        for (final session
            in _runtime.sessions.list(query(_maxLimit, 0)).sessions)
          if (filter(session)) session,
      ];
      page = all.skip(offset).take(limit).toList();
      total = all.length;
    }
    final end = offset + page.length;
    return {
      'ts': _hub.nowMs,
      // Not a file: where clients expect the name of the store.
      'path': 'sessions',
      'count': page.length,
      'totalCount': total,
      'limitApplied': limit,
      'offset': offset,
      'nextOffset': end < total ? end : null,
      'hasMore': end < total,
      'defaults': _relay.rows.defaults(
        agentId ?? _runtime.agents.defaultAgent.id,
      ),
      'sessions': [for (final session in page) _relay.rows.row(session)],
    };
  }

  static SessionQuery Function(int limit, int offset) _queryOf(
    Params params, {
    required String? agentId,
  }) {
    final archived = params.raw('archived') == 'all'
        ? null
        : params.boolean('archived') ?? false;
    final search = params.str('search')?.trim() ?? '';
    final hidesCron =
        params.flag('excludeCron') || params.flag('excludeCronKeys');
    final hidesSubagents =
        params.flag('excludeSubagents') || params.flag('excludeSubagentKeys');
    return (limit, offset) => SessionQuery(
      agentId: agentId,
      text: search.isEmpty ? null : search,
      excludeSources: {
        if (hidesCron) SessionSource.cron,
        if (hidesSubagents) SessionSource.subagent,
      },
      archived: archived,
      includeChildren: !hidesSubagents,
      limit: limit,
      offset: offset,
    );
  }

  /// The conditions of [params] the store does not know, or null if there are
  /// none.
  bool Function(SessionRecord session)? _filterOf(Params params) {
    // Nothing here belongs to a project, a group or somebody else.
    const without = [
      'projectId',
      'environmentId',
      'workspaceDir',
      'group',
      'creatorId',
      'ownerId',
    ];
    if (without.any((field) => (params.str(field) ?? '').isNotEmpty) ||
        params.flag('hasBoard') ||
        params.flag('snoozedOnly')) {
      return (_) => false;
    }
    final label = params.str('label');
    final pinned = params.boolean('pinned');
    final activeOnly = params.flag('activeOnly');
    final minutes = params.integer('activeMinutes', min: 1);
    final parentKey = params.str('spawnedBy', min: 1);
    if (label == null &&
        pinned == null &&
        !activeOnly &&
        minutes == null &&
        parentKey == null) {
      return null;
    }
    final since = minutes == null
        ? null
        : _hub.context.clock.now().subtract(Duration(minutes: minutes));
    final parent = parentKey == null
        ? null
        : _relay.book.target(parentKey).record?.id;
    return (session) =>
        (label == null || session.title == label) &&
        (pinned == null || session.isPinned == pinned) &&
        (!activeOnly || session.isRunning) &&
        (since == null || session.lastActivityAt.isAfter(since)) &&
        (parentKey == null || (parent != null && session.parentId == parent));
  }

  /// Folders for conversations, of which the phone has none.
  JsonMap groups(MethodCall call) => const {
    'groups': <Object?>[],
    'sectionOrder': <Object?>[],
  };

  // ---------------------------------------------------------------------------
  // One conversation

  JsonMap describe(MethodCall call) {
    final session = _target(call.params).record;
    return {'session': session == null ? null : _relay.rows.row(session)};
  }

  JsonMap preview(MethodCall call) {
    final params = call.params..require(const ['keys']);
    final keys = params.strings('keys', max: 200)!;
    final limit = min(params.integer('limit', min: 1) ?? 12, 50);
    final maxChars = params.integer('maxChars', min: 20) ?? 240;
    return {
      'ts': _hub.nowMs,
      'previews': [for (final key in keys) _previewOf(key, limit, maxChars)],
    };
  }

  JsonMap _previewOf(String key, int limit, int maxChars) {
    final SessionRecord? session;
    try {
      session = _relay.book.target(key).record;
    } on OpenClawError {
      return {'key': key, 'status': 'missing', 'items': const <Object?>[]};
    }
    if (session == null) {
      return {'key': key, 'status': 'missing', 'items': const <Object?>[]};
    }
    // Between two texts there may be a few calls of tools.
    final page = _runtime.sessions.messages(
      session.id,
      MessageQuery(limit: limit * 4),
    );
    final items = [
      for (final message in page.messages)
        if (isShown(message) &&
            (message.role == 'user' || message.role == 'assistant') &&
            message.text.trim().isNotEmpty)
          {
            'role': message.role,
            'text': clipText(
              _relay.scrub(message.displayText ?? message.text),
              maxChars,
            ),
          },
    ];
    return {
      'key': key,
      'status': items.isEmpty ? 'empty' : 'ok',
      'items': items.skip(max(0, items.length - limit)).toList(),
    };
  }

  JsonMap search(MethodCall call) {
    final params = call.params;
    final text = params.requireStr('query', max: 4096);
    final limit = params.integer('limit', min: 1, max: 25) ?? 10;
    final only = params.strings('sessionKeys', max: 200)?.toSet();
    final hits = _runtime.sessions.search(
      text,
      agentId: agentFilter(_runtime, params.str('agentId', min: 1)),
      // Some are left out below.
      limit: limit * 4,
    );
    final results = [
      for (final (index, hit) in hits.indexed)
        if (hit.messageId != null &&
            (hit.role == 'user' || hit.role == 'assistant'))
          if (_relay.book.keyOf(hit.session) case final key
              when only == null || only.contains(key))
            {
              'sessionKey': key,
              'sessionId': hit.session.id,
              'messageId': '${hit.messageId}',
              'role': hit.role,
              'timestamp':
                  (hit.at ?? hit.session.lastActivityAt).millisecondsSinceEpoch,
              'snippet': _relay.scrub(hit.snippet),
              // The store sorts by relevance but gives no number.
              'score': 1 / (index + 1),
            },
    ];
    return {
      'results': results.take(limit).toList(),
      if (results.length > limit) 'truncated': true,
    };
  }

  /// Finds a conversation by key, id, or label.
  JsonMap resolve(MethodCall call) {
    final params = call.params;
    final agentId = agentFilter(_runtime, params.str('agentId', min: 1));
    final key = params.str('key')?.trim() ?? '';
    final sessionId = params.str('sessionId')?.trim() ?? '';
    final label = params.str('label')?.trim() ?? '';
    if ([key, sessionId, label].where((e) => e.isNotEmpty).length != 1) {
      throw OpenClawError.invalid(
        key.isEmpty && sessionId.isEmpty && label.isEmpty
            ? 'Either key, sessionId, or label is required'
            : 'Provide either key, sessionId, or label (not multiple)',
      );
    }
    final SessionTarget? found;
    if (key.isNotEmpty) {
      found = _relay.book.target(key, agentId: agentId);
    } else if (sessionId.isNotEmpty) {
      found = _relay.book.targetOfId(sessionId);
    } else {
      final matches = [
        for (final session
            in _runtime.sessions
                .list(SessionQuery(agentId: agentId, limit: _maxLimit))
                .sessions)
          if (session.title == label) session,
      ];
      if (matches.length > 1) {
        final keys = matches.map(_relay.book.keyOf).join(', ');
        throw OpenClawError.invalid(
          'Multiple sessions found with label: $label ($keys)',
        );
      }
      found = matches.isEmpty ? null : _relay.book.targetOf(matches.single);
    }
    if (found == null || found.record == null) {
      if (params.flag('allowMissing')) return const {'ok': false};
      throw OpenClawError.invalid(
        label.isEmpty
            ? 'No session found: ${key.isEmpty ? sessionId : key}'
            : 'No session found with label: $label',
      );
    }
    return {'ok': true, 'key': found.key, 'agentId': found.agentId};
  }

  /// The programs that run for a conversation: the phone keeps none running
  /// after the tool that started it.
  JsonMap processes(MethodCall call) {
    final target = _target(call.params);
    final session = target.record;
    if (session == null) {
      throw OpenClawError.invalid('No session found: ${target.key}');
    }
    return {
      'sessionId': session.id,
      'processes': const <Object?>[],
      'truncated': false,
    };
  }

  // ---------------------------------------------------------------------------
  // Listening

  JsonMap subscribe(MethodCall call) {
    _relay.transcripts.of(call.from).toAll = true;
    return const {'subscribed': true};
  }

  JsonMap open(MethodCall call) {
    final params = call.params;
    final target = _target(params);
    final withApprovals =
        params.flag('includeApprovals') && call.scopes.allows(Scope.approvals);
    _relay.transcripts.open(call.from, target, withApprovals: withApprovals);
    final history = params.object('initialHistory');
    return {
      'subscribed': true,
      'key': target.key,
      'agentId': target.agentId,
      if (withApprovals) 'approvalReplay': _approvals(target),
      if (history != null)
        'initialHistory': {
          'ok': true,
          'payload': ChatHistory(_hub)
              .page(history, target, rawKey: params.requireStr('key')),
        },
    };
  }

  JsonMap _approvals(SessionTarget target) {
    final session = target.record;
    return {
      'sessionKey': target.key,
      'updatedAtMs': _hub.nowMs,
      'approvals': [
        if (session != null)
          for (final prompt
              in _runtime.interactions
                  .open(sessionId: session.id)
                  .whereType<ApprovalPrompt>())
            approvalSnapshot(prompt, scrub: _relay.scrub, say: _runtime.say),
      ],
      'truncated': false,
    };
  }

  JsonMap leave(MethodCall call) {
    final target = _target(call.params);
    _relay.transcripts.of(call.from).leave(target.key);
    return {'subscribed': false, 'key': target.key};
  }
}
