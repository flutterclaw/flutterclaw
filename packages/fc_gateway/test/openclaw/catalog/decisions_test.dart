import 'package:fc_gateway/src/openclaw/auth/scopes.dart';
import 'package:fc_gateway/src/openclaw/methods/method_table.dart';
import 'package:fc_gateway/src/openclaw/wire/errors.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';
import 'decisions.dart';
import 'reference_methods.dart';

/// Method name to the scope the reference asks for.
final Map<String, String> _reference = {
  for (final MapEntry(key: scope, value: names) in referenceMethods.entries)
    for (final name in names.trim().split(RegExp(r'\s+'))) name: scope,
};

const Map<String, String> _scopes = {
  'read': Scope.read,
  'write': Scope.write,
  'admin': Scope.admin,
  'pairing': Scope.pairing,
  'talk': Scope.talk,
  'sessions.read': Scope.sessionsRead,
  'cron': Scope.cron,
  'approvals': Scope.approvals,
};

/// Where the scope here differs from the reference, which decides by what a
/// request asks for.
const Map<String, String> _dynamicScopes = {
  'channels.pairing.approve': Scope.admin,
  'node.invoke': Scope.write,
  'talk.config': Scope.read,
};

void main() {
  late MethodTable table;
  setUp(() async => table = (await Lab.open()).module.hub.table);

  test('the reference list is complete', () {
    expect(_reference, hasLength(603));
    expect(
      decidedNames.where((name) => !_reference.containsKey(name)),
      isEmpty,
      reason: 'the table invents no method',
    );
  });

  test('every method of the reference is handled as the table says', () {
    final wrong = <String>[];
    for (final name in _reference.keys) {
      final decision = decisionFor(name);
      final entry = table[name];
      switch (decision) {
        case Decision.core:
          continue;
        case Decision.absent:
          if (entry != null) wrong.add('$name is registered');
        case Decision.served || Decision.neutral:
          if (entry == null) wrong.add('$name is missing');
        case Decision.refused || Decision.unknownToNodes:
          if (entry == null) wrong.add('$name is missing');
          if (entry?.isAdvertised ?? false) wrong.add('$name is advertised');
      }
    }
    expect(wrong, isEmpty);
  });

  test('clients get an answer to what they ask on their own', () {
    Set<String> names(String text) => text.trim().split(RegExp(r'\s+')).toSet();
    expect({
      for (final name in names(askedByClients))
        if (table[name] == null) name,
    }, names(leftOutByClients));
  });

  test('no method outside the reference is registered', () {
    expect([
      for (final entry in table.entries)
        if (!_reference.containsKey(entry.name)) entry.name,
    ], isEmpty);
  });

  test('operators need the scope of the reference, and nodes are nodes', () {
    final wrong = <String>[];
    for (final MapEntry(key: name, value: scope) in _reference.entries) {
      final decision = decisionFor(name);
      final entry = table[name];
      if (decision == Decision.core || entry == null) continue;
      if (decision == Decision.unknownToNodes) {
        if (!entry.forNodes) wrong.add('$name: node');
        continue;
      }
      if (scope == 'node') {
        if (entry.forOperators || !entry.forNodes) wrong.add('$name: node');
        continue;
      }
      final wanted = _dynamicScopes[name] ?? _scopes[scope]!;
      if (entry.scope != wanted) wrong.add('$name: ${entry.scope} != $wanted');
    }
    expect(wrong, isEmpty);
  });

  test('a reader can change nothing', () {
    final reader = ScopeSet(const [Scope.read]);
    for (final name in const [
      'config.patch',
      'cron.add',
      'agents.create',
      'agents.files.set',
      'node.pair.approve',
      'node.rename',
      'node.invoke',
      'tools.invoke',
      'voicewake.set',
    ]) {
      expect(
        () => table.authorize(name, isNode: false, scopes: reader),
        throwsA(
          isA<OpenClawError>().having(
            (e) => e.message,
            'message',
            startsWith('missing scope: '),
          ),
        ),
        reason: name,
      );
    }
  });

  test('a node may call only what is for nodes', () {
    final none = ScopeSet.empty;
    for (final name in const ['config.get', 'node.list', 'node.invoke']) {
      expect(
        () => table.authorize(name, isNode: true, scopes: none),
        throwsA(isA<OpenClawError>()),
        reason: name,
      );
    }
    for (final name in const ['node.event', 'skills.bins', 'health']) {
      expect(table.authorize(name, isNode: true, scopes: none).name, name);
    }
  });

  test('what is refused says why', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    for (final name in _reference.keys) {
      if (decisionFor(name) != Decision.refused) continue;
      final error = await wire.refusal(name);
      // There are no user accounts to be one of.
      final code = name == 'users.self' ? 'FORBIDDEN' : 'UNAVAILABLE';
      expect(error['code'], code, reason: name);
      expect(error['message'], isNot(contains('unknown method')), reason: name);
    }
  });

  test('what needs no parameter answers a new phone', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    for (final name in const [
      'health',
      'health.ping',
      'status',
      'system-presence',
      'last-heartbeat',
      'update.status',
      'agents.list',
      'agent.identity.get',
      'models.list',
      'models.authStatus',
      'config.get',
      'config.schema',
      'cron.list',
      'cron.status',
      'cron.runs',
      'tools.catalog',
      'skills.status',
      'commands.list',
      'voicewake.get',
      'voicewake.routing.get',
      'channels.status',
      'channels.pairing.list',
      'usage.status',
      'usage.cost',
      'tts.status',
      'tts.providers',
      'talk.config',
      'talk.catalog',
      'users.prefs.get',
      'node.list',
      'node.pair.list',
    ]) {
      final reply = await wire.ask(name);
      expect(reply['ok'], isTrue, reason: '$name: $reply');
    }
  });
}
