import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart' show FakeWhatsApp;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'version1_link.dart';

/// A phone on which 2.0.0 was, and now this version is.
///
/// Its home is the work of 2.0.0, which made it of the data of version 1 in `old`:
/// `moved` was only opened once since then, and with `lived` somebody has lived.
/// `outside.json` is what the keychains held.
final class MovedPhone {
  MovedPhone(this.kind) {
    addTearDown(() => folder.deleteSync(recursive: true));
    final unpacked = Process.runSync('tar', [
      '-xzf',
      'test/fixtures/moved-2.0.0.tar.gz',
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
  void change(JsonMap patch) => _patch('$home/config.json', patch);

  void changeAgent(String agent, JsonMap patch) =>
      _patch('$home/agents/$agent/agent.json', patch);

  /// Has it in version 1 from the beginning.
  void changeOld(JsonMap patch) => _patch('${old.path}/config.json', patch);

  /// Has [json] as the file [name] in the workspace of the first agent of
  /// version 1, or of [agent].
  void writeOld(String name, Object json, {int agent = 1}) =>
      File('${old.path}/agents/11111111-aaaa-4bbb-8ccc-00000000000$agent/$name')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(json is String ? json : jsonEncode(json));

  /// What 2.0.0 made of a scheduled task [id], which nobody has touched since.
  void hadMoved(
    String id, {
    required String task,
    String cron = '0 9 * * *',
    bool isOn = true,
  }) => _run(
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
  void hasChanged(String id) => _run(
    "UPDATE cron_jobs SET revision = 2, changed_by = 'owner', "
    'changed_at = 1796896860 WHERE id = ?',
    [id],
  );

  /// The tools that are allowed in the routine [id].
  Set<String> permissionsOf(String id) => {
    for (final row in _run(
      'SELECT tool_name FROM approval_rules WHERE job_id = ?',
      [id],
    ))
      row['tool_name']! as String,
  };

  /// What is at [key] in `state.db`.
  String? stored(String key) =>
      _run('SELECT value FROM state_meta WHERE key = ?', [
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
    _run('UPDATE sessions SET id = ? WHERE id = ?', [session, was]);
    _run('UPDATE messages SET session_id = ? WHERE session_id = ?', [
      session,
      was,
    ]);
  }

  /// Puts [value] where 2.0.0 had it in `state.db`.
  void store(String key, String value) => _run(
    'INSERT OR REPLACE INTO state_meta (key, value) VALUES (?, ?)',
    [key, value],
  );

  /// The conversation in the chat [before] was in [chat] on [id]. Returns its id.
  String _nameChat(String before, String id, String chat) {
    final renamed = _run(
      'UPDATE sessions SET source = ?1, chat_id = ?2, '
      "session_key = 'agent:default:' || ?1 || ':direct:' || ?2 "
      'WHERE chat_id = ?3 RETURNING id',
      [id, chat, before],
    );
    return '${renamed.single['id']}';
  }

  ResultSet _run(String sql, List<Object?> values) {
    final db = sqlite3.open('$home/state.db');
    try {
      return db.select(sql, values);
    } finally {
      db.close();
    }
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
  void hasTried(int tries) => _patch('$home/migration.json', {'tries': tries});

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

  Future<Contents> contents() => _contentsOf(home, host.secrets);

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
    return _contentsOf(_newHome, secrets);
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

/// When it has this version.
final DateTime today = DateTime.utc(2026, 12, 29, 12);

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

/// What of version 1 is in a home, without the times and counts that depend on
/// the way.
final class Contents {
  const Contents(
    this.settings,
    this.agents,
    this.routines,
    this.secrets,
    this.permissions,
  );

  final JsonMap settings;
  final JsonMap agents;
  final Map<String, String> routines;
  final Map<String, String> secrets;

  /// The tools that each routine may use.
  final Map<String, Set<String>> permissions;

  List<Object> get all => [settings, agents, routines, secrets, permissions];
}

Future<Contents> _contentsOf(String home, FakeSecrets secrets) async {
  final settings = readJson('$home/config.json');
  final agents = <String, Object?>{
    for (final file in Directory('$home/agents').listSync(recursive: true))
      if (file is File && !file.path.contains(RegExp(r'/\.trash/|\.tmp$')))
        file.path.substring(home.length + 1): file.path.endsWith('.json')
            ? ({...readJson(file.path)}..removeWhere(
                (key, value) =>
                    const {'revision', 'created_at'}.contains(key) ||
                    '$value' == '[]',
              ))
            : file.readAsStringSync(),
  };
  final all = {...secrets.values};
  final runtime = await LocalRuntime.open(
    home: home,
    host: FakeHost()..secrets.values.addAll(all),
    llm: ({required providers, required credentials, required environment}) =>
        ScriptedModel(),
    version: '2.1.0',
    httpClient: MockClient((_) async => http.Response('', 503)),
    clock: ManualClock(today),
  );
  final permissions = <String, Set<String>>{};
  for (final rule in runtime.tools.rules()) {
    if (rule.routineId case final id?) {
      (permissions[id] ??= {}).add(rule.toolName);
    }
  }
  final routines = {
    for (final job in runtime.cron.jobs())
      job.id: [
        job.agentId,
        job.name,
        job.state.name,
        jsonEncode(job.schedule.toJson()),
        job.prompt,
        job.deliver?.channel,
      ].join(' | '),
  };
  await runtime.close(grace: Duration.zero);
  return Contents(settings, agents, routines, all, permissions);
}

void _patch(String path, JsonMap patch) =>
    File(path).writeAsStringSync(jsonEncode(_merged(readJson(path), patch)));

/// [json] with the values of [patch]. Null takes one away.
JsonMap _merged(JsonMap json, JsonMap patch) => {
  for (final key in {...json.keys, ...patch.keys})
    if (!patch.containsKey(key))
      key: json[key]
    else if (patch[key] case final value?)
      key: switch (asJsonMap(value)) {
        final inner? => _merged(asJsonMap(json[key]) ?? const {}, inner),
        null => value,
      },
};

JsonMap readJson(String path) =>
    tryDecodeJsonObject(File(path).readAsStringSync())!;

/// What [after] has that is not so in [before], by its place. Null is what was
/// taken away.
JsonMap changesIn(JsonMap before, JsonMap after, [String at = '']) => {
  for (final key in {...before.keys, ...after.keys})
    if (canonicalJson(before[key]) != canonicalJson(after[key]))
      ...switch ((asJsonMap(before[key]), asJsonMap(after[key]))) {
        (final was?, final now?) => changesIn(was, now, '$at$key.'),
        _ => {'$at$key': after[key]},
      },
};

Future<void> until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('The condition did not come true');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}
