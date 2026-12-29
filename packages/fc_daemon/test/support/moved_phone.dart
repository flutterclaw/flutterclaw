import 'dart:convert';
import 'dart:io';

import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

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
  );

  Future<void> moveRest({SecretStore? secrets}) => moveRestIn(
    from: _from,
    home: home,
    secrets: secrets ?? host.secrets,
    clock: ManualClock(_today),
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
    final node = await LocalNode.start(
      NodeOptions(home: home, version: '2.1.0'),
      host: host,
      // No test opens ports that another one could have.
      configure: {
        'gateway': {'enabled': false},
      },
      clock: ShiftedClock()..offset = _today.difference(DateTime.now()),
      llm: ({required providers, required credentials, required environment}) =>
          ScriptedModel(),
      whatsApp: null,
      channelKinds: channels.values.toList(),
    );
    addTearDown(node.close);
    await channels['telegram']!.connected;
    return (node: node, channels: channels);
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
  const Contents(this.settings, this.agents, this.routines, this.secrets);

  final JsonMap settings;
  final JsonMap agents;
  final Map<String, String> routines;
  final Map<String, String> secrets;

  List<Object> get all => [settings, agents, routines, secrets];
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
    clock: ManualClock(_today),
  );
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
  return Contents(settings, agents, routines, all);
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
