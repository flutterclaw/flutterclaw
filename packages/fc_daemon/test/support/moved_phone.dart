import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart' show FakeWhatsApp;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'home_contents.dart';
import 'version1_link.dart';

export 'home_contents.dart';

/// A phone on which 2.0.0 was, and now this version is.
///
/// Its home is the work of 2.0.0, which made it of the data of version 1 in `old`:
/// `moved` was only opened once since then, and with `lived` somebody has lived.
/// The others were opened once as well, and have what 2.0.0 turned off or got
/// wrong: `accounts` has accounts and services, `keys` has the keys of accounts,
/// and with `picked` somebody had picked one of several accounts for their models
/// and had a key in reserve. In `knowing` two agents know a lot. `outside.json` is
/// what the keychains held.
final class MovedPhone {
  MovedPhone(this.kind) {
    addTearDown(() => folder.deleteSync(recursive: true));
    final unpacked = Process.runSync('tar', [
      '-xzf',
      'test/fixtures/${kind == 'lived' ? 'moved' : kind}-2.0.0.tar.gz',
      '-C',
      folder.path,
    ]);
    expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');
    final outside = readJson('${folder.path}/outside.json');
    _oldSecrets = outside.object('version1')!.cast<String, String>();
    host.secrets.values.addAll(outside.object(kind)!.cast<String, String>());
  }

  final String kind;
  final Directory folder = Directory.systemTemp.createTempSync('fc_rest_');
  final FakeHost host = FakeHost();
  late final Map<String, String> _oldSecrets;

  String get home => '${folder.path}/$kind/flutterclaw';
  Directory get old => Directory('${folder.path}/documents/flutterclaw');
  JsonMap get settings => readJson('$home/config.json');

  /// As somebody could have done it with 2.0.0.
  void change(JsonMap patch) => patchJson('$home/config.json', patch);

  void changeAgent(String agent, JsonMap patch) =>
      patchJson('$home/agents/$agent/agent.json', patch);

  /// Runs [sql] in the home and returns the rows.
  List<Row> inHome(String sql, [List<Object?> values = const []]) =>
      queryHome(home, sql, values);

  /// The keys for the account [provider], in the order in which they are tried.
  List<String> keysAt(String provider) => [
    for (final key in _storedAt(provider)) key.str('secret')!,
  ];

  /// What may be shown of them.
  List<JsonMap> hintsAt(String provider) => [
    for (final row in inHome('SELECT value FROM state_meta WHERE key = ?', [
      'credentials.$provider',
    ]))
      ...?tryDecodeJsonObject(row['value'] as String?)?.objects('accounts'),
  ];

  /// Somebody types [key] for the account [provider], which is [at] this host. It
  /// takes the place of the others, unless it [isReserve].
  void typeKey(
    String provider,
    String key, {
    required String at,
    bool isReserve = false,
  }) {
    final keys = [
      if (isReserve) ..._storedAt(provider),
      {'id': 'typed', 'host': at, 'kind': 'apiKey', 'secret': key},
    ];
    final hints = [
      if (isReserve) ...hintsAt(provider),
      {'id': 'typed', 'host': at, 'label': 'Typed'},
    ];
    host.secrets.values['provider.$provider'] = jsonEncode({
      'credentials': keys,
    });
    showKeys(provider, hints);
  }

  void showKeys(String provider, List<JsonMap> hints) =>
      store('credentials.$provider', jsonEncode({'accounts': hints}));

  /// Somebody removes the account [provider].
  void disconnect(String provider) {
    host.secrets.values.remove('provider.$provider');
    inHome('DELETE FROM state_meta WHERE key = ?', ['credentials.$provider']);
    change({
      'providers': {provider: null},
    });
  }

  List<JsonMap> _storedAt(String provider) =>
      tryDecodeJsonObject(host.secrets.values['provider.$provider'])
          ?.objects('credentials') ??
      const [];

  /// Has it in version 1 from the beginning.
  void changeOld(JsonMap patch) => patchJson('${old.path}/config.json', patch);

  /// Has [json] as the file [name] in the workspace of the first agent of
  /// version 1, or of [agent].
  void writeOld(String name, Object json, {int agent = 1}) {
    final agents = readJson('${old.path}/config.json')
        .objects('agent_profiles');
    File('${old.path}/${agents[agent - 1].str('workspace_path')}/$name')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(json is String ? json : jsonEncode(json));
  }

  /// 2.0.0 also said [kind] about [values] when it moved in.
  void hadSaid(MigrationNoticeKind kind, Map<String, Object> values) {
    final path = '$home/migration.json';
    patchJson(path, {
      'notices': [
        ...readJson(path).objects('notices'),
        MigrationNotice(kind, values).toJson(),
      ],
    });
  }

  /// What 2.0.0 made of a scheduled task [id], which nobody has touched since.
  void hadMoved(
    String id, {
    required String task,
    String cron = '0 9 * * *',
    bool isOn = true,
  }) => inHome(
    'INSERT INTO cron_jobs (id, profile_name, name, prompt, schedule, state, '
    "created_at) VALUES (?, 'default', ?, ?, ?, ?, 1793491200)",
    [
      id,
      id,
      task,
      jsonEncode({'kind': 'cron', 'expr': cron}),
      isOn ? 'active' : 'paused',
    ],
  );

  /// Somebody has changed the routine [id] with 2.0.0.
  void hasChanged(String id) => inHome(
    "UPDATE cron_jobs SET revision = 2, changed_by = 'owner', "
    'changed_at = 1796896860 WHERE id = ?',
    [id],
  );

  /// The tools that are allowed in the routine [id].
  Set<String> permissionsOf(String id) => {
    for (final row in inHome(
      'SELECT tool_name FROM approval_rules WHERE job_id = ?',
      [id],
    ))
      if (row['tool_name'] != ApprovalRule.ofSites) row['tool_name']! as String,
  };

  /// The sites that are allowed in the routine [id].
  Set<String> sitesOf(String id) => {
    for (final row in inHome(
      'SELECT label FROM approval_rules WHERE job_id = ? AND tool_name = ?',
      [id, ApprovalRule.ofSites],
    ))
      row['label']! as String,
  };

  /// The conversation of the routine [id] in version 1, which 2.0.0 brought over,
  /// has these [calls] at its end: the tool, the address and what it brought.
  void hadOpened(String id, List<(String, String, String)> calls) {
    const key = 'webchat:11111111-aaaa-4bbb-8ccc-000000000001';
    for (final name in ['session-1.jsonl', 'sessions.json']) {
      final it = File('${old.path}/workspace/sessions/$name');
      it.writeAsStringSync(
        it.readAsStringSync().replaceAll('"$key"', '"cron:$id"'),
      );
    }
    final session = inHome("SELECT id FROM sessions WHERE source = 'gui'")
        .single['id'];
    for (final (index, (tool, url, result)) in calls.indexed) {
      final toolCalls = jsonEncode([
        {
          'id': 'old$index',
          'name': tool,
          'arguments': jsonEncode({'url': url}),
        },
      ]);
      inHome(
        'INSERT INTO messages (session_id, role, timestamp, tool_calls) '
        "VALUES (?, 'assistant', 1793491200, ?)",
        [session, toolCalls],
      );
      inHome(
        'INSERT INTO messages (session_id, role, timestamp, content, '
        "tool_name, tool_call_id) VALUES (?, 'tool', 1793491200, ?, ?, ?)",
        [session, result, tool, 'old$index'],
      );
    }
  }

  /// What is at [key] in `state.db`.
  String? stored(String key) =>
      inHome('SELECT value FROM state_meta WHERE key = ?', [
            key,
          ]).firstOrNull?['value']
          as String?;

  /// [id] was the only messenger, with [then] in the settings of version 1 and
  /// [now] in what 2.0.0 made of them. Version 1 had up to three private [chats]
  /// there, and 2.0.0 brought them over. The earliest comes first.
  void hadOnly(
    String id, {
    JsonMap? then,
    JsonMap? now,
    required List<String> chats,
  }) {
    const none = {'telegram': null, 'discord': null, 'slack': null};
    changeOld({
      'channels': {...none, id: then},
    });
    change({
      'channels': {...none, id: now},
    });
    const stands = [
      ('session-2', 'telegram:100'),
      ('session-6', 'discord:9001'),
      ('session-7', 'discord:9002'),
    ];
    for (final (index, chat) in chats.indexed) {
      final (file, key) = stands[index];
      _nameChat(key.split(':').last, id, chat);
      for (final name in ['$file.jsonl', 'sessions.json']) {
        final it = File('${old.path}/workspace/sessions/$name');
        it.writeAsStringSync(
          it.readAsStringSync().replaceAll('"$key"', '"$id:$chat"'),
        );
      }
    }
  }

  /// Since 2.0.0 there is a conversation in [chat] on [id] that version 1 did not
  /// have. It begins with "Hello from discord:9002".
  void hasBegun(String id, String chat) {
    final was = _nameChat('9002', id, chat);
    const session = '20261215_100000_0a1b2c3d';
    inHome('UPDATE sessions SET id = ? WHERE id = ?', [session, was]);
    inHome('UPDATE messages SET session_id = ? WHERE session_id = ?', [
      session,
      was,
    ]);
  }

  /// Puts [value] where 2.0.0 had it in `state.db`.
  void store(String key, String value) => inHome(
    'INSERT OR REPLACE INTO state_meta (key, value) VALUES (?, ?)',
    [key, value],
  );

  /// The conversation in the chat [before] was in [chat] on [id]. Returns its id.
  String _nameChat(String before, String id, String chat) {
    final renamed = inHome(
      'UPDATE sessions SET source = ?1, chat_id = ?2, '
      "session_key = 'agent:default:' || ?1 || ':direct:' || ?2 "
      'WHERE chat_id = ?3 RETURNING id',
      [id, chat, before],
    );
    return '${renamed.single['id']}';
  }

  /// The only chat with the user was the one they have with themselves on
  /// WhatsApp. 2.0.0 took its conversations over and could do nothing with them.
  ///
  /// [names] are what version 1 called it in each of up to three conversations,
  /// the earliest first.
  void hadOnlyWhatsApp(String number, {required List<String> names}) {
    hadOnly('whatsapp', then: {'enabled': true}, chats: names);
    writeVersion1Link(whatsAppLink, number: number);
  }

  Directory get whatsAppLink =>
      Directory('${folder.path}/documents/whatsapp-auth');

  /// The app has died so often while it looked for the rest.
  void hasTried(int tries) =>
      patchJson('$home/migration.json', {'tries': tries});

  JsonMap settingsOf(String agent) =>
      readJson('$home/agents/$agent/agent.json');
  MigrationReport get report => readMigrationReport(home)!;

  /// The one of [movedInByThisVersion].
  MigrationReport get reportAsNew => readMigrationReport(_newHome)!;
  String get _newHome => '${folder.path}/new';

  LegacySource get _from => LegacySource(
    directory: old.path,
    readSecret: (key) async => _oldSecrets[key],
    whatsAppDirectory: whatsAppLink.path,
  );

  Future<void> moveRest({SecretStore? secrets}) => moveRestIn(
    from: _from,
    home: home,
    secrets: secrets ?? host.secrets,
    clock: ManualClock(today),
  );

  /// Somebody uses this version before it could look for the rest, for example
  /// because the storage was full then.
  Future<void> useBeforeTheRest() async {
    final runtime = await openHome(home, host);
    await runtime.close(grace: Duration.zero);
  }

  Future<Contents> contents() => contentsOf(home, host.secrets);

  /// What would be there if 2.0.0 had not been in between.
  Future<Contents> movedInByThisVersion() async {
    final secrets = FakeSecrets();
    final report = await migrateFromVersion1(
      from: _from,
      home: _newHome,
      secrets: secrets,
      clock: ManualClock(DateTime.utc(2026, 12, 10, 9)),
    );
    expect(report, isNotNull);
    return contentsOf(_newHome, secrets);
  }

  Future<({LocalNode node, Map<String, FakeChannel> channels})> start() async {
    final channels = {
      for (final id in ['telegram', 'discord', 'slack'])
        id: FakeChannel(id: id),
    };
    final set = settings.object('channels') ?? const {};
    final node = await startWith(channels.values.toList());
    for (final id in ['telegram', 'discord']) {
      if (set.object(id)?.flag('enabled') ?? false) {
        await channels[id]!.connected;
      }
    }
    return (node: node, channels: channels);
  }

  /// Starts it with [messengers] instead of those of the app.
  Future<LocalNode> startWith(List<ChannelKind> messengers) =>
      _start(channelKinds: messengers);

  /// Starts it with WhatsApp, for which [client] stands.
  Future<LocalNode> startWithWhatsApp(
    FakeWhatsApp client, {
    ScriptedModel? model,
  }) => _start(whatsApp: (_) async => client, model: model);

  Future<LocalNode> _start({
    List<ChannelKind>? channelKinds,
    WhatsAppFactory? whatsApp,
    ScriptedModel? model,
  }) async {
    final node = await LocalNode.start(
      NodeOptions(
        home: home,
        version: '2.1.0',
        version1Documents: '${folder.path}/documents',
      ),
      host: host,
      // No test opens ports that another one could have.
      configure: {
        'gateway': {'enabled': false},
      },
      clock: ShiftedClock()..offset = today.difference(DateTime.now()),
      llm: ({required providers, required credentials, required environment}) =>
          model ?? ScriptedModel(),
      whatsApp: whatsApp,
      channelKinds: channelKinds,
    );
    addTearDown(node.close);
    return node;
  }
}

/// A keychain that is locked again after some uses.
final class OpenForAWhile implements SecretStore {
  OpenForAWhile(this._secrets, this.left);

  final FakeSecrets _secrets;
  int left;

  FakeSecrets _use() => left-- > 0 ? _secrets : throw StateError('locked');

  @override
  Future<String?> read(String name) async => _use().read(name);

  @override
  Future<void> write(String name, String value) async =>
      _use().write(name, value);

  @override
  Future<void> delete(String name) async => _use().delete(name);
}

Future<void> until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('The condition did not come true');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}
