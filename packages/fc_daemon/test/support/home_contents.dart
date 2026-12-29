import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

/// When the phone has this version.
final DateTime today = DateTime.utc(2026, 12, 29, 12);

/// What of version 1 is in a home, without the times and counts that depend on
/// the way.
final class Contents {
  const Contents(
    this.settings,
    this.agents,
    this.routines,
    this.models,
    this.secrets,
    this.permissions,
  );

  final JsonMap settings;
  final JsonMap agents;
  final Map<String, String> routines;

  /// Of the conversations that have one of their own.
  final Map<String, String> models;
  final Map<String, String> secrets;

  /// The tools that each routine may use.
  final Map<String, Set<String>> permissions;

  /// Whatever changes together, and then the keychain.
  List<Object> get all => [
    settings, agents, routines, models, permissions, //
    secrets,
  ];
}

List<Row> queryHome(
  String home,
  String sql, [
  List<Object?> values = const [],
]) {
  final db = sqlite3.open('$home/state.db');
  try {
    return db.select(sql, values);
  } finally {
    db.close();
  }
}

Future<LocalRuntime> openHome(
  String home,
  FakeHost host, {
  ScriptedModel? model,
}) => LocalRuntime.open(
  home: home,
  host: host,
  llm: ({required providers, required credentials, required environment}) =>
      model ?? ScriptedModel(),
  version: '2.1.0',
  httpClient: MockClient((_) async => http.Response('', 503)),
  clock: ManualClock(today),
);

Future<Contents> contentsOf(String home, FakeSecrets secrets) async {
  final all = {...secrets.values};
  final runtime = await openHome(home, FakeHost()..secrets.values.addAll(all));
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
  final permissions = <String, Set<String>>{};
  for (final rule in runtime.tools.rules()) {
    if (rule.routineId case final id?) {
      (permissions[id] ??= {}).add(rule.toolName);
    }
  }
  await runtime.close(grace: Duration.zero);
  // The start of the runtime has a part in it.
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
  final models = {
    for (final row in queryHome(home, 'SELECT id, model FROM sessions'))
      if (row['model'] case final String model) '${row['id']}': model,
  };
  return Contents(settings, agents, routines, models, all, permissions);
}

void patchJson(String path, JsonMap patch) =>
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
