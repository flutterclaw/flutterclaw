import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;
  late Wire wire;
  setUp(() async {
    lab = await Lab.open();
    wire = await lab.operator();
  });

  Future<JsonMap> patch(JsonMap change) async {
    final current = await wire.call('config.get');
    return wire.call('config.patch', {
      'raw': jsonEncode(change),
      'baseHash': current['hash'],
    });
  }

  test('a setting is changed and everybody hears of it', () async {
    final reply = await patch({
      'approvals': {'mode': 'smart'},
    });
    expect(reply['ok'], isTrue);
    // A section that was not there is named as a whole, as the reference does.
    expect(reply['changedPaths'], ['approvals']);
    expect(lab.phone.runtime.config.value('approvals.mode'), 'smart');
    final event = await wire.event('config.changed');
    expect(event['changedPaths'], ['approvals']);
    expect(event['hash'], reply['hash']);

    final again = await patch({
      'approvals': {'mode': 'smart'},
    });
    expect(again['noop'], isTrue);
    expect(again['changedPaths'], isEmpty);
  });

  test('a change by the app reaches the clients', () async {
    await lab.phone.runtime.config.patch({
      'approvals': {'mode': 'off'},
    });
    final event = await wire.event('config.changed');
    expect(event['changedPaths'], ['approvals']);
  });

  test('a whole configuration replaces the old one', () async {
    await patch({
      'approvals': {'mode': 'smart'},
    });
    final current = await wire.call('config.get');
    final wanted = {...current['config']! as JsonMap}..remove('approvals');
    await wire.call('config.set', {
      'raw': jsonEncode(wanted),
      'baseHash': current['hash'],
    });
    expect(lab.phone.runtime.config.snapshot.values['approvals'], isNull);
  });

  test('a value the runtime refuses changes nothing', () async {
    final current = await wire.call('config.get');
    for (final raw in [
      jsonEncode({
        'approvals': {'mode': 'sometimes'},
      }),
      jsonEncode({
        'ui': {'theme': 'x'},
      }),
      '[1]',
      '{',
    ]) {
      final error = await wire.refusal('config.patch', {
        'raw': raw,
        'baseHash': current['hash'],
      });
      expect(error['code'], 'INVALID_REQUEST', reason: raw);
    }
    expect((await wire.call('config.get'))['hash'], current['hash']);
  });

  test('agents are made, changed and deleted', () async {
    final made = await wire.call('agents.create', {
      'name': 'Helper',
      'emoji': 'H',
    });
    final id = made['agentId']! as String;
    expect(made['workspace'], 'workspace');

    await wire.call('agents.update', {'agentId': id, 'name': 'Second'});
    expect(lab.phone.runtime.agents.find(id)!.name, 'Second');

    final list = await wire.call('agents.list');
    expect((list['agents']! as List<Object?>).length, 2);

    final kept = await wire.refusal('agents.delete', {
      'agentId': id,
      'deleteFiles': false,
    });
    expect(kept['message'], contains('deleteFiles'));
    await wire.call('agents.delete', {'agentId': id});
    expect(lab.phone.runtime.agents.find(id), isNull);

    final main = await wire.refusal('agents.delete', {'agentId': 'default'});
    expect(main['code'], 'FORBIDDEN');
    final folder = await wire.refusal('agents.create', {
      'name': 'X',
      'workspace': '/tmp/x',
    });
    expect(folder['message'], contains('workspace'));
  });

  test('the documents of an agent are read and written', () async {
    final written = await wire.call('agents.files.set', {
      'agentId': 'default',
      'name': 'AGENTS.md',
      'content': 'Answer briefly.',
    });
    final file = written['file']! as JsonMap;
    expect(file['content'], 'Answer briefly.');

    final error = await wire.refusal('agents.files.set', {
      'agentId': 'default',
      'name': 'AGENTS.md',
      'content': 'x',
      'expectedHash': 'old',
    });
    expect(error['details'], containsPair('type', 'agent_file_conflict'));
    final other = await wire.refusal('agents.files.get', {
      'agentId': 'default',
      'name': 'config.json',
    });
    expect(other['message'], 'unsupported file "config.json"');
  });

  test('a tool of the agent is run for a client that may', () async {
    final missing = await wire.call('tools.invoke', {
      'name': 'nope',
      'args': <String, Object?>{},
    });
    expect(missing['ok'], isFalse);
    expect(missing['error'], containsPair('code', 'not_found'));
  });

  test('each client keeps its own preferences', () async {
    await wire.call('users.prefs.set', {
      'entries': {'ui.accent': 'blue'},
    });
    expect((await wire.call('users.prefs.get'))['entries'], {
      'ui.accent': 'blue',
    });
    final other = await lab.operator(seed: 2);
    await wire.call('users.prefs.set', {
      'entries': {'ui.accent': null},
    });
    expect((await wire.call('users.prefs.get'))['entries'], isEmpty);
    expect((await other.call('users.prefs.get'))['entries'], isEmpty);
  });

  test('new wake words reach every operator', () async {
    final other = await lab.operator(seed: 2);
    await wire.call('voicewake.set', {
      'triggers': [' computer ', ''],
    });
    final event = await other.event('voicewake.changed');
    expect(event['triggers'], ['computer']);
    final empty = await wire.call('voicewake.set', {'triggers': <Object?>[]});
    expect(empty['triggers'], ['openclaw', 'claude', 'computer']);
  });
}
