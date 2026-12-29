import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

/// Features of Hermes the phone does not have, answered the way Hermes answers
/// when they are off, and the few small ones it does have.
void addMiscMethods(MethodTable table) {
  _addAbsent(table);
  table
    ..add('system.battery', family: MethodFamily.shared, handler: _battery)
    ..add(
      'reload.env',
      family: MethodFamily.shared,
      optional: {'session_id': Param.text},
      // There is no file of variables to read again.
      handler: (_) => const {'updated': 0},
    )
    ..add(
      'delegation.status',
      family: MethodFamily.shared,
      handler: _delegation,
    )
    ..add('prompt.history.list', handler: _history)
    ..add(
      'prompt.history.add',
      required: {'text': Param.text},
      handler: _remember,
    );
}

/// A method that always gives the same [answer].
void _fixed(
  MethodTable table,
  String name,
  JsonMap answer, {
  Map<String, Param> optional = const {},
  MethodFamily family = MethodFamily.shared,
}) =>
    table.add(name, family: family, optional: optional, handler: (_) => answer);

void _addAbsent(MethodTable table) {
  _fixed(table, 'free_tier.status', const {
    'has_guest': false,
    'enabled': false,
    'available': false,
    'notice_pending': false,
    'model': '',
    'label': '',
  });
  _fixed(table, 'provider.auth.status', const {'providers': <Object?>[]});
  _fixed(table, 'shared_metrics.status', const {
    'enabled': false,
    'send': false,
    'decided': true,
  });
  const rooms = {'rooms': <Object?>[], 'next_offset': null};
  const paging = {
    'include_disbanded': Param.flag,
    'limit': Param.whole,
    'offset': Param.whole,
  };
  _fixed(table, 'groups.list', rooms, optional: paging);
  _fixed(
    table,
    'groups.list_all',
    rooms,
    optional: paging,
    family: MethodFamily.canonical,
  );
  _fixed(table, 'plugins.list', const {
    'plugins': <Object?>[],
    'toolsets': <Object?>[],
    'portable_mcp_servers': <Object?>[],
  });
  // Desktop reports an error in every chat and on every page of an agent when
  // it cannot ask for these.
  _fixed(
    table,
    'connectors.list',
    const {'available': false, 'connectors': <Object?>[]},
    optional: {'owner': Param.object},
  );
  _fixed(table, 'vault.list', const {'items': <Object?>[]});
  _fixed(table, 'vault.sources', const {'sources': <Object?>[]});
  table
    ..add(
      'plugins.manage',
      family: MethodFamily.shared,
      optional: {
        'action': Param.text,
        for (final name in _pluginParams) name: Param.any,
      },
      handler: _plugins,
    )
    ..add(
      'rollback.list',
      family: MethodFamily.shared,
      required: {'session_id': Param.text},
      optional: {'undo_since': Param.any, 'undo_message_id': Param.any},
      handler: (call) {
        call.session();
        return const {'enabled': false, 'checkpoints': <Object?>[]};
      },
    );
  _fixed(
    table,
    'pet.info',
    const {'enabled': false},
    optional: {'knownRevision': Param.text},
  );
  _fixed(table, 'pet.info.meta', const {'enabled': false});
  _fixed(
    table,
    'wake.start',
    const {'started': false, 'reason': 'unsupported'},
    optional: {
      'surface': Param.text,
      'persist': Param.flag,
      'client_capture': Param.flag,
      'session_id': Param.text,
      'persist_if': Param.text,
    },
  );
  _fixed(
    table,
    'wake.stop',
    const {'stopped': false, 'disabled_persisted': false},
    optional: {'persist': Param.flag},
  );
  table.add(
    'wake.status',
    family: MethodFamily.shared,
    optional: {'surface': Param.text, 'client_capture': Param.flag},
    handler: (call) => {
      'listening': false,
      'owned_by_caller': false,
      'owner_surface': null,
      'phrase': '',
      'provider': '',
      'configured_surface': 'auto',
      'input_device': <String, Object?>{},
      'available': false,
      'hint': call.runtime.say('The phone does not listen for a wake word.'),
      'enabled': false,
      'audio_silent': false,
      'engine_error': '',
      'capture': 'client',
      'local_input_available': false,
      'sample_rate': 16000,
      'frame_length': 1280,
      'unheard': <Object?>[],
    },
  );
  // Terminals and Desktop report how they are used at every start. The answer
  // is the same whether it is counted or not; here it is thrown away.
  _fixed(
    table,
    'shared_metrics.startup_latency',
    const {'ok': true},
    optional: {
      'elapsed_ms': Param.any,
      'surface': Param.text,
      'launch_id': Param.text,
    },
  );
  _fixed(
    table,
    'shared_metrics.slash_command',
    const {'ok': true},
    optional: {'command': Param.text, 'session_id': Param.text},
  );
}

/// What the other actions take, so that they are refused for what they are.
const List<String> _pluginParams = [
  'key', 'name', 'enable', 'identifier', 'repo', 'catalog_name', 'force', //
  'ref', 'inspected_sha', 'capability_consent', 'accept_capabilities',
  'values', 'names',
];

/// There are no plugins to list, and none can be installed.
JsonMap _plugins(HermesCall call) {
  if ((call.optText('action') ?? 'list') != 'list') {
    throw unknownMethod(call.method);
  }
  return const {'plugins': <Object?>[], 'user_count': 0, 'bundled_count': 0};
}

JsonMap _battery(HermesCall call) {
  final status = call.runtime.host.status;
  final percent = status.batteryPercent;
  if (percent == null) return const {'available': false};
  final plugged = status.isCharging ?? false;
  return {
    'available': true,
    'percent': percent,
    'plugged': plugged,
    'category': switch (percent) {
      _ when plugged => 'good',
      < 10 => 'critical',
      < 20 => 'bad',
      < 40 => 'warn',
      _ => 'good',
    },
  };
}

/// The subagents working now.
JsonMap _delegation(HermesCall call) {
  final runtime = call.runtime;
  return {
    'active': [
      for (final session in runtime.sessions.active)
        if (session.source == SessionSource.subagent)
          {
            'subagent_id': session.id,
            'parent_id': session.parentId,
            'goal': session.title ?? session.preview,
            'model': session.model?.model,
            'started_at': session.turnStartedAt?.epochSeconds,
            'status': 'running',
            'tool_count': session.toolCallCount,
            'owner_agent_session_id': session.parentId,
          },
    ],
    'paused': false,
    'max_spawn_depth': switch (runtime.config.value('delegation.max_depth')) {
      final int depth => depth,
      _ => 3,
    },
    'max_concurrent_children': switch (runtime.config.value(
      'delegation.max_concurrent_children',
    )) {
      final int count => count,
      _ => 2,
    },
  };
}

const String _historyKey = 'hermes.prompt_history';
const int _historyEntries = 200;
const int _historyChars = 2000;

/// What the owner typed, newest first. It spans every conversation, so only a
/// client that may administer the phone reads or adds to it.
List<String> _entries(HermesCall call) {
  call.requireAdmin();
  final stored = call.runtime.storage.read(_historyKey);
  return switch (stored == null ? null : jsonDecode(stored)) {
    final List<Object?> items => items.whereType<String>().toList(),
    _ => [],
  };
}

JsonMap _history(HermesCall call) => {'entries': _entries(call)};

JsonMap _remember(HermesCall call) {
  final entries = _entries(call);
  final text = call.text('text').trim();
  // Text that looks like a credential is never kept.
  final keeps =
      text.isNotEmpty &&
      text.length <= _historyChars &&
      redactSecrets(text) == text;
  if (keeps) {
    final next = [text, ...entries.where((entry) => entry != text)];
    call.runtime.storage.write(
      _historyKey,
      jsonEncode(next.take(_historyEntries).toList()),
    );
  }
  return {'ok': true, 'remembered': keeps};
}
