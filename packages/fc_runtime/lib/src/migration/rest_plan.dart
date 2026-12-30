import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/catalog.dart';
import '../api/cron.dart';
import '../services/agents/agent_origins.dart';
import '../services/config/config_schema.dart';
import '../services/config/json_tree.dart';
import '../services/config/schema_check.dart';
import '../services/shared/atomic_file.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_trial.dart';

/// A value of a JSON file. It takes the place of the one with the digest [was],
/// and of nothing else. Null is one that is not there.
///
/// The value itself stays out of `state.db`, where this is kept for a while: 2.0.0
/// left keys in the addresses of services.
typedef ValueChange = ({List<String> path, String was, Object? now});

/// A text that takes the place of the one with the digest [was], in the same way.
/// An empty one takes the file away.
typedef TextChange = ({String was, String now});

String _digestOf(Object? value) =>
    '${sha256.convert(utf8.encode(canonicalJson(value)))}';

/// What is still to be added to a home that 2.0.0 made of version 1.
final class RestPlan {
  /// New ones, and those of 2.0.0 as they should be.
  final List<CronJob> routines = [];

  /// What routines may do.
  final List<ApprovalRule> rules = [];

  /// What is different about conversations, in this order.
  final List<({String id, Map<String, Object?> columns})> chats = [];

  /// By key in `state.db`.
  final Map<String, String?> meta = {};

  /// By name in the keychain.
  final Map<String, String> secrets = {};
  final Map<String, List<ValueChange>> _values = {};

  /// By their place in the home.
  final Map<String, TextChange> _texts = {};

  /// New files, by their place in the home.
  final Map<String, String> documents = {};

  /// What the user should know about these pieces.
  final List<MigrationNotice> notices = [];
  final List<({MigrationNoticeKind kind, String key, Object? value})> _settled =
      [];

  /// How many of each began to work with this.
  int addedRoutines = 0;

  /// Those of [addedRoutines] that were there already, and could not run.
  int repairedRoutines = 0;
  int addedServers = 0;
  int addedProviders = 0;

  /// Changes the value at [path] in [file], if that still [was] there.
  void change(
    String file,
    List<String> path, {
    required Object? was,
    required Object? now,
  }) => (_values[file] ??= []).add((path: path, was: _digestOf(was), now: now));

  void changeConfig(List<String> path, {Object? was, required Object? now}) =>
      change(LivedHome.configFile, path, was: was, now: now);

  /// Makes [now] of the text in [file], if that still [was] there.
  void changeText(String file, {required String was, required String now}) =>
      _texts[file] = (was: _digestOf(was), now: now);

  bool changes(String file) => _values.containsKey(file);

  /// The value at [path] in the settings of [home], with these changes.
  Object? settingIn(LivedHome home, List<String> path) => LivedHome.valueIn(
    _with(home.config, _values[LivedHome.configFile] ?? const []),
    path,
  );

  /// Takes the secret [name] over, if [trial] has one.
  void takeSecret(RestTrial trial, String name) {
    if (trial.secrets.collected[name] case final secret?) {
      secrets[name] = secret;
    }
  }

  /// Takes over what [trial] has at [key] in `state.db`, if there is something.
  void takeMeta(RestTrial trial, String key) {
    if (trial.home.meta.read(key) case final value?) meta[key] = value;
  }

  /// Takes over what [trial] says of [kind] and [about].
  void addNotices(
    RestTrial trial,
    MigrationNoticeKind kind, {
    Map<String, Object> about = const {},
  }) => notices.addAll(
    trial.journal.notices.where(
      (notice) =>
          notice.kind == kind &&
          about.entries.every((it) => notice.values[it.key] == it.value),
    ),
  );

  /// What 2.0.0 said of [kind] about [value] is not so any more.
  void settle(MigrationNoticeKind kind, String key, Object? value) =>
      _settled.add((kind: kind, key: key, value: value));

  /// Takes over all of [part].
  void add(RestPlan part) {
    routines.addAll(part.routines);
    rules.addAll(part.rules);
    chats.addAll(part.chats);
    meta.addAll(part.meta);
    secrets.addAll(part.secrets);
    for (final MapEntry(:key, :value) in part._values.entries) {
      (_values[key] ??= []).addAll(value);
    }
    _texts.addAll(part._texts);
    documents.addAll(part.documents);
    notices.addAll(part.notices);
    _settled.addAll(part._settled);
    addedRoutines += part.addedRoutines;
    repairedRoutines += part.repairedRoutines;
    addedServers += part.addedServers;
    addedProviders += part.addedProviders;
  }

  /// Drops the changes of [config] that the runtime would not understand. There
  /// are none, unless something here is wrong. Returns where they are.
  List<String> dropInvalid(JsonMap config) {
    final all = _values[LivedHome.configFile] ?? const [];
    final issues = checkSchema(configSchema, _with(config, all));
    bool isWrong(ValueChange change) => issues.any(
      (issue) => Iterable<int>.generate(
        change.path.length < issue.path.length
            ? change.path.length
            : issue.path.length,
      ).every((index) => change.path[index] == issue.path[index]),
    );
    final wrong = all.where(isWrong).toList();
    if (wrong.isNotEmpty) all.removeWhere(wrong.contains);
    return [for (final change in wrong) change.path.join('.')];
  }

  /// What is left to do in the files, and to tell. [first] is the report of
  /// 2.0.0.
  RestOfFiles files(MigrationReport first, {required DateTime now}) =>
      RestOfFiles._(
        _values,
        _texts,
        documents,
        MigrationReport(
          finishedAt: first.finishedAt,
          // Each is counted once, where it began to work.
          counts: first.counts + MigrationCounts(routines: -repairedRoutines),
          notices: [
            for (final notice in first.notices)
              if (!_settled.any(
                (it) =>
                    it.kind == notice.kind && it.value == notice.values[it.key],
              ))
                notice,
          ],
          later: _hasNews
              ? MigrationReport(
                  finishedAt: now,
                  counts: MigrationCounts(
                    routines: addedRoutines,
                    mcpServers: addedServers,
                    providers: addedProviders,
                  ),
                  notices: notices,
                )
              : null,
        ),
      );

  /// Whether there is something to tell. A setting that is as it was in version 1
  /// needs no words.
  bool get _hasNews =>
      addedRoutines + addedServers + addedProviders > 0 || notices.isNotEmpty;
}

/// The part of a [RestPlan] that comes after everything in `state.db`. It is
/// kept there until it is done, whatever happens to the app meanwhile.
final class RestOfFiles {
  const RestOfFiles._(this._values, this._texts, this._documents, this.report);

  static RestOfFiles? tryParse(String? text) {
    final json = tryDecodeJsonObject(text);
    if (json == null) return null;
    return RestOfFiles._(
      {
        for (final MapEntry(:key, :value)
            in (json.object('values') ?? const {}).entries)
          key: [
            for (final item in value! as List<Object?>)
              if (item case [
                final List<Object?> path,
                final String was,
                final now,
              ])
                (path: path.cast<String>(), was: was, now: now),
          ],
      },
      {
        for (final MapEntry(:key, :value)
            in (json.object('texts') ?? const {}).entries)
          if (value case [final String was, final String now])
            key: (was: was, now: now),
      },
      (json.object('documents') ?? const {}).cast<String, String>(),
      MigrationReport.fromJson(json.object('report') ?? const {}),
    );
  }

  final Map<String, List<ValueChange>> _values;
  final Map<String, TextChange> _texts;
  final Map<String, String> _documents;
  final MigrationReport report;

  String get text => jsonEncode({
    'values': {
      for (final MapEntry(:key, :value) in _values.entries)
        key: [
          for (final change in value) [change.path, change.was, change.now],
        ],
    },
    'texts': {
      for (final MapEntry(key: file, value: (:was, :now)) in _texts.entries)
        file: [was, now],
    },
    'documents': _documents,
    'report': report.toJson(),
  });

  /// Writes the files in [home]. Doing it again changes nothing.
  void applyTo(String home) {
    for (final MapEntry(key: name, value: changes) in _values.entries) {
      final path = p.join(home, name);
      final text = readRegularText(path);
      final before = tryDecodeJsonObject(text);
      final isConfig = name == LivedHome.configFile;
      final canBeNew =
          isConfig ||
          p.basename(name) == AgentOrigins.fileName && _isFree(home, name);
      // An agent that is gone stays so, and a damaged file is for the runtime.
      if (before == null && (text != null || !canBeNew)) continue;
      final after = _with(before ?? const {}, changes);
      if (canonicalJson(after) == canonicalJson(before)) continue;
      // Its copy as well, or a key that was in an address would stay there.
      if (isConfig) writeJsonAtomically('$path.bak', after);
      writeJsonAtomically(path, after);
    }
    for (final MapEntry(key: name, value: (:was, :now)) in _texts.entries) {
      final path = p.join(home, name);
      if (_digestOf(readRegularText(path)) != was) continue;
      now.isEmpty ? File(path).deleteSync() : writeTextAtomically(path, now);
    }
    for (final MapEntry(key: name, value: text) in _documents.entries) {
      if (_isFree(home, name)) writeTextAtomically(p.join(home, name), text);
    }
  }

  /// Whether the file [name] can be made for an agent that is still there.
  /// Whatever has the name by now is of the agent or of the user.
  static bool _isFree(String home, String name) {
    FileSystemEntityType typeOf(Iterable<String> parts) =>
        FileSystemEntity.typeSync(
          p.joinAll([home, ...parts]),
          followLinks: false,
        );
    final parts = p.split(name);
    // The workspace is made when something is put into it.
    return typeOf(parts.take(2)) == FileSystemEntityType.directory &&
        const {
          FileSystemEntityType.directory,
          FileSystemEntityType.notFound,
        }.contains(typeOf(parts.take(3))) &&
        typeOf(parts) == FileSystemEntityType.notFound;
  }
}

/// [json] with those of [changes] whose place still looks as they expect it.
JsonMap _with(JsonMap json, List<ValueChange> changes) {
  var result = json;
  for (final (:path, :was, :now) in changes) {
    final there = _digestOf(LivedHome.valueIn(json, path));
    if (there != was || !_hasRoom(json, path)) continue;
    var patch = now;
    for (final key in path.reversed) {
      patch = {key: patch};
    }
    result = mergePatch(result, patch! as JsonMap);
  }
  return result;
}

/// Whether nothing but objects is on the way to [path].
bool _hasRoom(JsonMap json, List<String> path) =>
    Iterable<int>.generate(path.length).skip(1).every((length) {
      final parent = LivedHome.valueIn(json, path.take(length).toList());
      return parent == null || asJsonMap(parent) != null;
    });
