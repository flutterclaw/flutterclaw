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
/// The others were opened once as well, and have what 2.0.0 turned off or got
/// wrong: `accounts` has accounts and services, `keys` has the keys of accounts,
/// and with `picked` somebody had picked one of several accounts for their models
/// and had a key in reserve. `outside.json` is what the keychains held.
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
  void change(JsonMap patch) => _patch('$home/config.json', patch);

  void changeAgent(String agent, JsonMap patch) =>
      _patch('$home/agents/$agent/agent.json', patch);

  /// Runs [sql] in the home and returns the rows.
  List<Row> inHome(String sql, [List<Object?> values = const []]) =>
      _query(home, sql, values);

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
      inHome('INSERT OR REPLACE INTO state_meta (key, value) VALUES (?, ?)', [
        'credentials.$provider',
        jsonEncode({'accounts': hints}),
      ]);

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
  void changeOld(JsonMap patch) => _patch('${old.path}/config.json', patch);

  /// The only chat with the user was the one they have with themselves on
  /// WhatsApp. 2.0.0 took its conversations over and could do nothing with them.
  ///
  /// [names] are what version 1 called it in each of up to three conversations,
  /// the earliest first.
  void hadOnlyWhatsApp(String number, {required List<String> names}) {
    const others = {'telegram': null, 'discord': null, 'slack': null};
    changeOld({
      'channels': {
        ...others,
        'whatsapp': {'enabled': true},
      },
    });
    change({'channels': others});
    writeVersion1Link(whatsAppLink, number: number);
    final db = sqlite3.open('$home/state.db');
    for (final (index, name) in names.indexed) {
      db.execute(
        "UPDATE sessions SET source = 'whatsapp', chat_id = ?1, "
        "session_key = 'agent:default:whatsapp:direct:' || ?1 "
        'WHERE chat_id = ?2',
        [
          name,
          const ['100', '9001', '9002'][index],
        ],
      );
    }
    db.close();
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
    clock: ManualClock(_today),
  );

  /// Somebody uses this version before it could look for the rest, for example
  /// because the storage was full then.
  Future<void> useBeforeTheRest() async {
    final runtime = await _open(home, host);
    await runtime.close(grace: Duration.zero);
  }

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
    final node = await _start(channelKinds: channels.values.toList());
    if (settings.object('channels')?['telegram'] != null) {
      await channels['telegram']!.connected;
    }
    return (node: node, channels: channels);
  }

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
      clock: ShiftedClock()..offset = _today.difference(DateTime.now()),
      llm: ({required providers, required credentials, required environment}) =>
          model ?? ScriptedModel(),
      whatsApp: whatsApp,
      channelKinds: channelKinds,
    );
    addTearDown(node.close);
    return node;
  }
}

final DateTime _today = DateTime.utc(2026, 12, 29, 12);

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
    this.models,
    this.secrets,
  );

  final JsonMap settings;
  final JsonMap agents;
  final Map<String, String> routines;

  /// Of the conversations that have one of their own.
  final Map<String, String> models;
  final Map<String, String> secrets;

  /// Whatever changes together, and then the keychain.
  List<Object> get all => [settings, agents, routines, models, secrets];
}

List<Row> _query(String home, String sql, [List<Object?> values = const []]) {
  final db = sqlite3.open('$home/state.db');
  try {
    return db.select(sql, values);
  } finally {
    db.close();
  }
}

Future<LocalRuntime> _open(String home, FakeHost host) => LocalRuntime.open(
  home: home,
  host: host,
  llm: ({required providers, required credentials, required environment}) =>
      ScriptedModel(),
  version: '2.1.0',
  httpClient: MockClient((_) async => http.Response('', 503)),
  clock: ManualClock(_today),
);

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
  final runtime = await _open(home, FakeHost()..secrets.values.addAll(all));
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
  final models = {
    for (final row in _query(home, 'SELECT id, model FROM sessions'))
      if (row['model'] case final String model) '${row['id']}': model,
  };
  return Contents(settings, agents, routines, models, all);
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
