import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../services/shared/atomic_file.dart';

/// Something the user should know about the migration. The app has a sentence
/// for each; [MigrationNotice.values] fill its gaps.
enum MigrationNoticeKind {
  /// The settings could not be read. Agents were found by their directories.
  /// `recovered` tells whether an older copy of the settings was used.
  settingsDamaged,

  /// A file could not be read and is missing. `file` is its place in the old
  /// data, unless its name comes from the user.
  fileUnreadable,

  /// `lost` lines of the chat `session` could not be read, `saved` messages are
  /// there. Without `session`, nothing of a chat could be saved.
  chatDamaged,

  /// The list of chats named `count` chats whose messages are gone.
  chatsMissing,

  /// `count` pictures or files of the chat `session` were damaged.
  attachmentsDamaged,

  /// `count` entries of `document` (`memory` or `user`) of `agent` did not fit
  /// and are in the notes of the day of the migration, `file`.
  memoryOverLimit,

  /// The document `document` of `agent` was longer than allowed and was cut.
  documentCut,

  /// The skill `skill` of `agent` could not be read and is not offered.
  skillUnreadable,

  /// The routine `job` is paused, see `reason`, a [RoutineIssue].
  routinePaused,

  /// The routine `job` of `agent` runs only on the days in its schedule. Version 1
  /// ran it every day.
  routineOnItsDays,

  /// Routines may do what they did in version 1, which asked about nothing.
  routinesMayGoOn,

  /// The heartbeat of `agent` became the routine `job`, and `isOn` tells
  /// whether it runs.
  heartbeatIsRoutine,

  /// The routine `job` waits for a place, and needs a permission for it that
  /// version 1 did not ask for.
  placeNeedsPermission,

  /// `name`, a rule, watcher or place (`rule`, `watcher`, `fence` in `what`),
  /// has nothing that corresponds to it in version 2. `reason` is `address` for
  /// a page that cannot be reached safely, `outside` for a file that is not in
  /// the workspace, and `condition` for anything else.
  automationLeftOut,

  /// Everybody could write to `channel`. Now the user is asked about new people.
  channelNowAsks,

  /// The user had chosen that everybody can write to `channel`. That is still so,
  /// with fewer tools for people they have not added.
  channelStaysOpen,

  /// `channel` uses the user's own number, where unknown people got a code or an
  /// answer. Now only people they add get one.
  channelNowListed,

  /// `channel` answered in groups and goes on there, with fewer tools. On Discord
  /// version 1 did not say which of its chats were groups, so maybe in none.
  channelGroupsGoOn,

  /// The link of `channel` could not be brought over, and has to be made again.
  /// Its chats are there.
  channelUnsupported,

  /// The MCP server `server` is a program. It waits until the user allows it to
  /// run in Linux.
  mcpServerAsks,

  /// The MCP server `server` is turned off. `reason` is `noAddress`, or `headers`
  /// if one of its headers cannot be sent. 2.0.0 also did so because of any other
  /// header, and said `address` when there was no encryption or a key in the
  /// address.
  mcpServerOff,

  /// The key of `kind` (`provider`, `channel`, `mcp`, `search`, `gateway`,
  /// `email`) for `name` was missing and has to be entered again.
  secretMissing,

  /// The email account `account` has no address or no servers one could sign in
  /// to, and has to be entered again.
  mailAccountUnusable,

  /// The provider `name` is turned off, because nothing can be sent to its
  /// address. `reason` is `noAddress`, or a `password` or `query` that is in it.
  /// 2.0.0 gave no reason, and also turned those off that are not encrypted.
  providerOff,

  /// The address of `name`, an account or an MCP server (`provider` or `mcp` in
  /// `kind`), is on the internet and not encrypted. It goes on like that.
  addressNotEncrypted,

  /// The model of `agent`, or the default one without `agent`, is unknown.
  modelUnknown,

  /// The tool `tool` was turned off. Nothing in version 2 corresponds to it.
  toolRuleDropped,

  /// The gateway was reachable from the network, and still is. `again` when 2.0.0
  /// had closed it in between.
  gatewayStaysOpen,

  /// The user had chosen a key for the gateway that is short. Programs go on with
  /// it.
  gatewayKeyIsShort,

  /// Version 2 has no web search service `service`.
  searchServiceUnsupported,

  /// The `count` items of the action center of `agent` that were not dismissed
  /// are in `file` of its workspace. There is no action center any more.
  actionCenterKept,

  /// Plugins are not run any more.
  pluginsLeftOut,
}

/// Why a routine is paused.
enum RoutineIssue {
  /// Its schedule could not be read.
  schedule,

  /// Its day of the month and its weekday had to match together, on days for
  /// which cron has no words.
  dayAndWeekday,

  /// It belonged to an agent that was not active, so it did not run.
  dormant,

  /// Its only date is over, and version 1 stopped in the middle of it, so it may
  /// have done its work.
  missed,

  /// Its task was empty or too long.
  task,

  /// It noted that something happened, and nothing was to be done then.
  noTask,

  /// It waited for something that version 1 never told it.
  neverRan,

  /// There are more routines than allowed.
  tooMany,
}

@immutable
final class MigrationNotice {
  MigrationNotice(this.kind, [Map<String, Object> values = const {}])
    : values = Map.unmodifiable(values);

  final MigrationNoticeKind kind;

  /// Names the user gave, ids and numbers. Never a secret and never something
  /// that was written in a chat.
  final Map<String, Object> values;

  JsonMap toJson() => {'kind': kind.name, 'values': values};

  /// Null for a kind that another version has and this one does not.
  static MigrationNotice? _fromJson(JsonMap json) {
    final kind = MigrationNoticeKind.values.asNameMap()[json.str('kind')];
    if (kind == null) return null;
    return MigrationNotice(kind, {
      for (final MapEntry(:key, :value)
          in (json.object('values') ?? const {}).entries)
        if (value is String || value is num || value is bool) key: value!,
    });
  }

  @override
  String toString() => 'MigrationNotice(${kind.name}, $values)';
}

/// How much was brought over.
@immutable
final class MigrationCounts {
  const MigrationCounts({
    this.agents = 0,
    this.chats = 0,
    this.messages = 0,
    this.attachments = 0,
    this.providers = 0,
    this.channels = 0,
    this.routines = 0,
    this.skills = 0,
    this.memories = 0,
    this.mcpServers = 0,
  });

  factory MigrationCounts._fromJson(JsonMap json) => MigrationCounts(
    agents: json.integer('agents') ?? 0,
    chats: json.integer('chats') ?? 0,
    messages: json.integer('messages') ?? 0,
    attachments: json.integer('attachments') ?? 0,
    providers: json.integer('providers') ?? 0,
    channels: json.integer('channels') ?? 0,
    routines: json.integer('routines') ?? 0,
    skills: json.integer('skills') ?? 0,
    memories: json.integer('memories') ?? 0,
    mcpServers: json.integer('mcp_servers') ?? 0,
  );

  final int agents;
  final int chats;

  /// Of all chats, with those that were taken back or summarized.
  final int messages;
  final int attachments;
  final int providers;
  final int channels;
  final int routines;
  final int skills;
  final int memories;
  final int mcpServers;

  MigrationCounts operator +(MigrationCounts other) => MigrationCounts(
    agents: agents + other.agents,
    chats: chats + other.chats,
    messages: messages + other.messages,
    attachments: attachments + other.attachments,
    providers: providers + other.providers,
    channels: channels + other.channels,
    routines: routines + other.routines,
    skills: skills + other.skills,
    memories: memories + other.memories,
    mcpServers: mcpServers + other.mcpServers,
  );

  JsonMap toJson() => {
    'agents': agents,
    'chats': chats,
    'messages': messages,
    'attachments': attachments,
    'providers': providers,
    'channels': channels,
    'routines': routines,
    'skills': skills,
    'memories': memories,
    'mcp_servers': mcpServers,
  };
}

/// What became of the data of version 1.
@immutable
final class MigrationReport {
  MigrationReport({
    required this.finishedAt,
    required this.counts,
    List<MigrationNotice> notices = const [],
    this.later,
  }) : notices = List.unmodifiable(notices);

  factory MigrationReport.fromJson(JsonMap json) => MigrationReport(
    finishedAt: dateTimeFromEpochSeconds(json.number('finished_at') ?? 0),
    counts: MigrationCounts._fromJson(json.object('counts') ?? const {}),
    notices: [
      for (final notice in json.objects('notices'))
        ?MigrationNotice._fromJson(notice),
    ],
    later: switch (json.object('later')) {
      final later? => MigrationReport.fromJson(later),
      null => null,
    },
  );

  final DateTime finishedAt;
  final MigrationCounts counts;
  final List<MigrationNotice> notices;

  /// What came over afterwards: 2.0.0 made this home, and left things behind that
  /// a newer version has a place for. Null when there is nothing to tell.
  final MigrationReport? later;

  /// This with what came [later], as if all of it had come at once.
  MigrationReport get whole => switch (later) {
    final later? => MigrationReport(
      finishedAt: finishedAt,
      counts: counts + later.counts,
      notices: [...notices, ...later.notices],
    ),
    null => this,
  };

  JsonMap toJson() => {
    'finished_at': finishedAt.epochSeconds,
    'counts': counts.toJson(),
    'notices': [for (final notice in notices) notice.toJson()],
    'later': ?later?.toJson(),
  };
}

String _reportPath(String home) => p.join(home, 'migration.json');

/// What the migration can bring over. The one of 2.0.0 wrote no number.
const int _version = 2;

void writeMigrationReport(String home, MigrationReport report) =>
    writeJsonAtomically(_reportPath(home), {
      'version': _version,
      ...report.toJson(),
    });

/// The report of the migration that made the data directory [home], or null
/// when it did not come from version 1.
MigrationReport? readMigrationReport(String home) {
  final json = tryDecodeJsonObject(readRegularText(_reportPath(home)));
  return json == null ? null : MigrationReport.fromJson(json);
}

/// Puts what [now] makes of each notice into the report of [home], if there is one.
/// Null takes a notice out.
void changeNotices(
  String home,
  MigrationNotice? Function(MigrationNotice notice) now,
) {
  final json = tryDecodeJsonObject(readRegularText(_reportPath(home)));
  if (json == null) return;
  final before = MigrationReport.fromJson(json).notices;
  final after = [for (final notice in before) ?now(notice)];
  if (after.length == before.length && after.every(before.contains)) return;
  writeJsonAtomically(_reportPath(home), {
    ...json,
    'notices': [for (final notice in after) notice.toJson()],
  });
}

/// Whether 2.0.0 made [home] from version 1, and nobody has looked yet for what
/// its migration left behind.
bool isRestMissing(String home) {
  final json = tryDecodeJsonObject(readRegularText(_reportPath(home)));
  return json != null && (json.integer('version') ?? 1) < _version;
}

/// Counts in the report of [home] that somebody begins to look for the rest, and
/// returns how often that was.
int countTryForRest(String home) => _addTry(home, 1);

/// Takes the last [countTryForRest] back. The first one stays: something may have
/// been begun.
void forgetTryForRest(String home) => _addTry(home, -1);

int _addTry(String home, int more) {
  final json = tryDecodeJsonObject(readRegularText(_reportPath(home)))!;
  final tries = ((json.integer('tries') ?? 0) + more).clamp(1, 1000);
  writeJsonAtomically(_reportPath(home), {...json, 'tries': tries});
  return tries;
}
