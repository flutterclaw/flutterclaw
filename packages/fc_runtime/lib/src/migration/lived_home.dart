import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef, knownProviderInfos;
import 'package:path/path.dart' as p;

import '../services/shared/atomic_file.dart';
import '../store/codec.dart';
import '../store/cron_store.dart';
import '../store/ledger_store.dart';
import '../store/rule_store.dart';
import '../store/session_store.dart';
import '../store/state_db.dart';
import '../tools/net/host_kind.dart';
import 'agent_import.dart';
import 'migration_failure.dart';
import 'migration_report.dart';

/// The data directory as 2.0.0 and its user have left it, while nobody else has
/// it open.
final class LivedHome {
  LivedHome._(this.path, this.first, this.config, this.db)
    : sessions = SessionStore(db, StoreCodec(path)),
      cron = CronStore(db),
      rules = RuleStore(db),
      meta = MetaStore(db);

  factory LivedHome.open(String path, {required MigrationReport first}) {
    final text = readRegularText(p.join(path, configFile));
    final config = text == null
        ? const <String, Object?>{}
        : tryDecodeJsonObject(text);
    if (config == null) {
      // The runtime puts the copy in its place when it starts.
      throw const MigrationPostponed(MigrationObstacle.storageUnavailable);
    }
    return LivedHome._(
      path,
      first,
      config,
      StateDb.open(p.join(path, 'state.db')),
    );
  }

  static const String configFile = 'config.json';

  /// The settings of the agent [id], in the home.
  static String agentFile(String id) => 'agents/$id/agent.json';

  final String path;

  /// The report of 2.0.0, which made this from version 1.
  final MigrationReport first;

  /// What the file has, without the defaults.
  final JsonMap config;
  final StateDb db;
  final SessionStore sessions;
  final CronStore cron;
  final RuleStore rules;
  final MetaStore meta;

  Object? valueAt(List<String> path) => valueIn(config, path);

  static Object? valueIn(JsonMap json, List<String> path) {
    Object? at = json;
    for (final key in path) {
      at = asJsonMap(at)?[key];
    }
    return at;
  }

  /// The settings of the messenger [id], or null when there is none. One that was
  /// removed leaves an empty entry.
  JsonMap? messenger(String id) =>
      switch (asJsonMap(valueAt(['channels', id]))) {
        final entry? when entry.isNotEmpty => entry,
        _ => null,
      };

  /// The people and groups on the messenger [id] that the user has turned down.
  Set<String> deniedOn(String id) => {
    ...?tryDecodeJsonObject(meta.read('app.channels.$id.requests'))
        ?.object('denied')
        ?.keys,
  };

  /// The settings of [agent], or null when it is gone. Another one can have its
  /// id by now, but was made after those of version 1.
  ///
  /// The time that version 1 wrote for it says less: it depends on the time zone
  /// in which it is read.
  JsonMap? settingsOf(PlannedAgent agent) {
    final json = tryDecodeJsonObject(
      readRegularText(p.join(path, agentFile(agent.id))),
    );
    final made = json?.number('created_at') ?? 0;
    return made < first.finishedAt.epochSeconds + 0.001 ? json : null;
  }

  /// Whether 2.0.0 said [kind] about the one that has the [name] at [key]. If it
  /// did not say that it had turned something off, then the user has.
  bool wasTold(MigrationNoticeKind kind, String key, String name) =>
      first.notices.any((it) => it.kind == kind && it.values[key] == name);

  /// Whether the account at [provider] is there and turned on.
  bool hasProvider(String provider) =>
      switch (asJsonMap(valueAt(['providers', provider]))) {
        final entry? => entry['enabled'] != false,
        null => false,
      };

  /// Whether [model] could answer. A server of one's own may ask for no key.
  bool canUse(ModelRef model) {
    final ModelRef(:provider) = model;
    if (!hasProvider(provider)) return false;
    if (hasKeys(provider)) return true;
    final entry = asJsonMap(valueAt(['providers', provider]))!;
    final url = Uri.tryParse(entry.text('base_url') ?? '');
    if (url == null || url.host.isEmpty) return false;
    final isOwn =
        entry['wire'] != 'bedrock' &&
        knownProviderInfos.every((info) => info.id != provider);
    return isOwn || isAtHome(url);
  }

  /// Whether there is a key for the account at [provider].
  bool hasKeys(String provider) => keysOf(provider).isNotEmpty;

  /// What may be shown of the keys at [provider], in the order in which they are
  /// tried.
  List<JsonMap> keysOf(String provider) =>
      shownKeys(meta.read('credentials.$provider'));

  /// The keys in [hints], which `state.db` keeps for a provider.
  static List<JsonMap> shownKeys(String? hints) =>
      tryDecodeJsonObject(hints)?.objects('accounts') ?? const [];

  /// Whether nothing is at [place] in the home.
  bool isFree(String place) =>
      FileSystemEntity.typeSync(p.join(path, place), followLinks: false) ==
      FileSystemEntityType.notFound;

  void close() => db.close();
}

/// Where a conversation is that 2.0.0 has brought over, and that is still there.
typedef KeptChat = ({
  String id,
  String agentId,
  String source,
  String? chatId,
  String? chatType,
  DateTime usedAt,
});

/// All conversations of [home], by the last part of their id. For those of
/// version 1 it was made from the name of the file.
Map<String, KeptChat> keptChats(LivedHome home) => {
  for (final row in home.db.select(
    'SELECT id, profile_name, source, chat_id, chat_type, last_activity_at '
    'FROM sessions',
  ))
    row.str('id').split('_').last: (
      id: row.str('id'),
      agentId: row.str('profile_name'),
      source: row.str('source'),
      chatId: row.strOrNull('chat_id'),
      chatType: row.strOrNull('chat_type'),
      usedAt: row.time('last_activity_at'),
    ),
};
