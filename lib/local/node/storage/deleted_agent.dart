import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../this_phone.dart' show Trouble, TroubleKind;
import 'agent_ties.dart';
import 'chat_lines.dart';
import 'returning_chat.dart';
import 'trash.dart';

final Logger _log = Logger('app.trash');

/// What the runtime does not keep when it deletes an agent: its chats, its
/// routines and where it answers. It is written into the folder of the agent,
/// which goes to the trash and is deleted for good with it.
String _keptIn(String agentHome) => p.join(agentHome, '.deleted.jsonl');

/// Set while an agent is being taken back, with the name of its entry in the
/// trash. Whoever is interrupted goes on with the same agent.
String _returningIn(String agentHome) => p.join(agentHome, '.returning');

/// Deletes an agent so that [restoreAgent] can bring it back with its chats and
/// routines. Returns its `TrashItem.id`.
Future<String?> deleteAgent(ClawRuntime runtime, String agentId) async {
  final agent = runtime.agents.find(agentId);
  if (agent == null) {
    throw const Trouble(TroubleKind.notFound, detail: 'No such agent.');
  }
  final others = runtime.agents.all.where((other) => other.id != agent.id);
  if (others.isEmpty) {
    throw const Trouble(
      TroubleKind.unsupported,
      detail: 'The last agent cannot be deleted.',
    );
  }
  // What a turn is writing would be missing.
  for (final session in runtime.sessions.active) {
    if (session.agentId == agent.id) {
      await runtime.prompts.interrupt(
        session.id,
        reason: StopReason.sessionDeleted,
      );
    }
  }
  final kept = _keptIn(agent.home);
  final trash = p.join(runtime.identity.home, 'agents', trashName);
  final String? entry;
  try {
    await _keep(runtime, agent.id, kept);
    if (agent.isDefault) {
      await runtime.agents.save(others.first.copyWith(isDefault: true));
    }
    entry = await newEntryAfter(trash, () => runtime.agents.delete(agent.id));
  } on Object {
    if (agent.isDefault && runtime.agents.find(agent.id) != null) {
      await _makeDefaultAgain(runtime, agent.id);
    }
    if (File(kept).existsSync()) File(kept).deleteSync();
    rethrow;
  }
  return idOfEntry(runtime, trash, entry);
}

Future<void> _makeDefaultAgain(ClawRuntime runtime, String id) async {
  final agent = runtime.agents.find(id);
  if (agent == null || agent.isDefault) return;
  try {
    await runtime.agents.save(agent.copyWith(isDefault: true));
  } on RuntimeRefusal catch (refusal) {
    _log.warning('Another agent stays the default: ${refusal.reason.token}');
  }
}

Future<void> _keep(ClawRuntime runtime, String agentId, String path) async {
  final out = File('$path.new').openWrite();
  void write(String kind, JsonMap value) =>
      out.writeln(jsonEncode({kind: value}));
  try {
    write('ties', tiesOf(runtime, agentId));
    for (final job in runtime.cron.jobs(agentId: agentId)) {
      if (job.state != CronJobState.completed) {
        write('routine', routineToJson(job));
      }
    }
    final blobs = <String>{};
    final chats = _chatsOf(runtime, agentId);
    final before = _predecessorsIn(runtime, chats);
    for (final session in chats) {
      write('chat', SavedChat.of(session, after: before[session.id]).toJson());
      await for (final message in _messagesOf(runtime, session.id)) {
        write('message', messageToJson(message));
        for (final part in message.media) {
          if (blobs.add(part.blob.sha256)) await _keepFile(runtime, part);
        }
      }
      // Not everything in memory at once.
      await out.flush();
    }
  } finally {
    await out.close();
  }
  File('$path.new').renameSync(path);
}

/// Oldest first: restored in this order, they are listed as before.
List<SessionRecord> _chatsOf(ClawRuntime runtime, String agentId) {
  final chats = <SessionRecord>[];
  String? cursor;
  do {
    final page = runtime.sessions.list(
      SessionQuery(
        agentId: agentId,
        archived: null,
        includeHidden: true,
        includeReplaced: true,
        excludeSources: const {SessionSource.subagent},
        limit: 200,
        cursor: cursor,
      ),
    );
    chats.addAll(page.sessions);
    cursor = page.nextCursor;
  } while (cursor != null);
  return chats.reversed.toList();
}

/// The chat that each of [chats] has replaced, if it has. A chat that a new one
/// has replaced is not listed, but found, by the user and by the agent.
Map<String, String> _predecessorsIn(
  ClawRuntime runtime,
  List<SessionRecord> chats,
) {
  final latest = <String, SessionRecord>{};
  final before = <String, String>{};
  final byAge = [...chats]..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  for (final chat in byAge) {
    final live = runtime.sessions.resolve(chat.id);
    if (latest[live] case final earlier?) before[chat.id] = earlier.id;
    latest[live] = chat;
  }
  return before;
}

/// As the user sees the chat. A summary for the model stands next to what it
/// sums up, so it is left out; the runtime makes another one when it needs it.
Stream<MessageRecord> _messagesOf(ClawRuntime runtime, String id) async* {
  const size = 200;
  for (var offset = 0; ; offset += size) {
    if (runtime.sessions.find(id) == null) return;
    final page = runtime.sessions.messages(
      id,
      MessageQuery(limit: size, offset: offset, newestFirstPage: false),
    );
    for (final message in page.messages) {
      if (message.displayKind != 'compaction') yield message;
    }
    if (!page.hasMore) return;
    // Other work of the agent goes on.
    await Future<void>.delayed(Duration.zero);
  }
}

/// Files that no message needs are deleted 30 days after somebody brought them.
/// Bringing it again starts that time over, and it takes no space.
Future<void> _keepFile(ClawRuntime runtime, MediaPart part) async {
  try {
    await runtime.media.import(
      runtime.media.open(part.blob),
      name: part.name ?? 'file',
      mimeType: part.mimeType,
    );
  } on RuntimeRefusal catch (refusal) {
    if (refusal.reason == RefusalReason.storageUnavailable) rethrow;
    _log.info('A file of a chat is gone: ${refusal.reason.token}');
  }
}

/// The name of the agent in the trash at [path].
String nameOfDeletedAgent(String path) =>
    _settingsIn(path).text('name') ?? _idOf(p.basename(path));

String _idOf(String entry) => entry.split('-').skip(2).join('-');

JsonMap _settingsIn(String path) {
  final file = File(p.join(path, 'agent.json'));
  try {
    return tryDecodeJsonObject(file.readAsStringSync()) ?? const {};
  } on FileSystemException {
    return const {};
  }
}

/// Brings an agent back, with everything it had.
///
/// It can be interrupted at any point and called again: files are moved one by
/// one, chats and settings have names under which the runtime knows them, and
/// the entry leaves the trash at the end.
Future<void> restoreAgent(ClawRuntime runtime, TrashEntry entry) async {
  final settings = _settingsIn(entry.path);
  final agent =
      _returning(runtime, entry.name) ??
      await _newAgent(runtime, entry, name: settings.text('name'));
  for (final child in Directory(entry.path).listSync(followLinks: false)) {
    final name = p.basename(child.path);
    if (name == 'agent.json' || name == p.basename(_keptIn(''))) continue;
    _bring(child, p.join(agent.home, name));
  }
  await runtime.agents.save(
    _withSettings(runtime.agents.find(agent.id)!, settings),
  );
  final kept = File(_keptIn(entry.path));
  if (kept.existsSync()) await _bringBack(runtime, agent.id, entry.name, kept);
  final mark = File(_returningIn(agent.home));
  await Directory(entry.path).delete(recursive: true);
  if (mark.existsSync()) mark.deleteSync();
}

AgentProfile? _returning(ClawRuntime runtime, String entry) {
  for (final agent in runtime.agents.all) {
    final mark = File(_returningIn(agent.home));
    if (mark.existsSync() && mark.readAsStringSync() == entry) return agent;
  }
  return null;
}

Future<AgentProfile> _newAgent(
  ClawRuntime runtime,
  TrashEntry entry, {
  required String? name,
}) async {
  final id = _idOf(entry.name);
  final agent = await runtime.agents.create(
    AgentDraft(
      name: name ?? id,
      // Somebody else can have it by now.
      id: runtime.agents.find(id) == null ? id : null,
    ),
  );
  File(_returningIn(agent.home)).writeAsStringSync(entry.name, flush: true);
  return agent;
}

/// Moves [from] to [to]. Folders are merged, and a file takes the place of the
/// one that the new agent began with.
void _bring(FileSystemEntity from, String to) {
  switch (FileSystemEntity.typeSync(to, followLinks: false)) {
    case FileSystemEntityType.directory when from is Directory:
      for (final child in from.listSync(followLinks: false)) {
        _bring(child, p.join(to, p.basename(child.path)));
      }
    case FileSystemEntityType.directory:
      _bring(from, '$to.restored');
    case FileSystemEntityType.notFound:
      from.renameSync(to);
    default:
      if (from is Directory) File(to).deleteSync();
      from.renameSync(to);
  }
}

/// Keys as in the `agent.json` of the runtime.
AgentProfile _withSettings(AgentProfile agent, JsonMap settings) {
  final mode = ApprovalMode.values.asNameMap()[settings.str('approval_mode')];
  return agent.copyWith(
    name: settings.text('name'),
    emoji: settings.str('emoji'),
    hue: settings.integer('hue')?.clamp(0, 9),
    description: settings.str('description'),
    model: ModelRef.tryParse(settings.str('model') ?? ''),
    fallbacks: [
      for (final text in settings.strings('fallbacks'))
        ?ModelRef.tryParse(text),
    ],
    effort: ReasoningEffort.values.asNameMap()[settings.str('effort')],
    temperature: settings.number('temperature')?.clamp(0, 2),
    maxOutputTokens: settings.integer('max_output_tokens')?.clamp(256, 1000000),
    approvalMode: mode,
    disabledToolsets: settings.strings('disabled_toolsets').toSet(),
    maxTurns: settings.integer('max_turns')?.clamp(1, 500),
  );
}

Future<void> _bringBack(
  ClawRuntime runtime,
  String agentId,
  String entry,
  File kept,
) async {
  final media = p.join(runtime.identity.home, 'media');
  final returned = <String, String>{};
  var ties = const <String, Object?>{};
  SavedChat? chat;
  var messages = <MessageRecord>[];
  final routines = <JsonMap>[];
  Future<void> store() async {
    final done = chat;
    if (done != null && messages.isNotEmpty) {
      returned[done.id] = await bringBackChat(
        runtime,
        agentId,
        'restore-$entry-${done.id}',
        done,
        messages,
        replaces: returned[done.after],
      );
    }
    messages = [];
  }

  final lines = kept
      .openRead()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    final json = tryDecodeJsonObject(line) ?? const {};
    if (json.object('routine') case final routine?) {
      routines.add(routine);
    } else if (json.object('ties') case final kept?) {
      ties = kept;
    } else if (json.object('chat') case final next?) {
      await store();
      chat = SavedChat.fromJson(next);
    } else if (json.object('message') case final message?) {
      final record = messageFromJson(
        message,
        sessionId: '',
        pathOf: (sha256) => p.join(media, sha256.substring(0, 2), sha256),
      );
      if (record != null) messages.add(record);
    }
  }
  await store();
  await _addRoutines(runtime, agentId, routines);
  // Last, so that nobody begins a chat in a messenger before the old one is back.
  await tieAgain(runtime, agentId, ties);
}

/// The routines get new ids. One that runs after another follows that one, so
/// it comes later and learns its new id.
Future<void> _addRoutines(
  ClawRuntime runtime,
  String agentId,
  List<JsonMap> routines,
) async {
  final ids = <String, String>{};
  var left = [...routines];
  while (left.isNotEmpty) {
    final later = <JsonMap>[];
    for (final json in left) {
      final schedule = json.object('schedule') ?? const {};
      final before = schedule.str('event') == 'after'
          ? schedule.text('job_id')
          : null;
      if (before != null &&
          !ids.containsKey(before) &&
          left.any((other) => other.text('id') == before)) {
        later.add(json);
        continue;
      }
      final id = await _addRoutine(runtime, agentId, {
        ...json,
        if (before != null)
          'schedule': {...schedule, 'job_id': ids[before] ?? before},
      });
      if (id != null) ids[json.text('id') ?? ''] = id;
    }
    // None of them can come before the others.
    if (later.length == left.length) return;
    left = later;
  }
}

/// The id it has now, or null when it did not come back.
Future<String?> _addRoutine(
  ClawRuntime runtime,
  String agentId,
  JsonMap json,
) async {
  final draft = routineFromJson(json, agentId: agentId);
  if (draft == null) return null;
  final there = runtime.cron
      .jobs(agentId: agentId)
      .where((job) => job.name == draft.name && job.prompt == draft.prompt)
      .firstOrNull;
  if (there != null) return there.id;
  try {
    final job = await runtime.cron.create(draft, by: Principal.owner);
    if (json.flag('paused')) {
      await runtime.cron.save(job.copyWith(state: CronJobState.paused));
    }
    return job.id;
  } on RuntimeRefusal catch (refusal) {
    // Such as one whose only time is over.
    _log.info('A routine did not come back: ${refusal.reason.token}');
    return null;
  }
}
