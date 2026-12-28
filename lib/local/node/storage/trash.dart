import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/storage.dart';
import '../../this_phone.dart' show Trouble, TroubleKind;
import '../trouble_of.dart';
import 'deleted_agent.dart';

final Logger _log = Logger('app.trash');

/// Where the runtime puts what is deleted: a hidden folder next to where it was.
/// Its name starts with the moment. See `Trash` in `fc_runtime`, which deletes
/// it for good after [keep].
const String trashName = '.trash';
const Duration keep = Duration(days: 30);
final RegExp _entryName = RegExp(r'^(\d{8}T\d{6}Z)-[0-9a-f]{6}-(.+)$');

/// Something in a trash.
final class TrashEntry {
  const TrashEntry._({
    required this.trash,
    required this.name,
    required this.kind,
    required this.deletedAt,
    required this.wasCalled,
    this.agentId,
  });

  /// Path of the folder it is in.
  final String trash;
  final String name;
  final TrashKind kind;
  final DateTime deletedAt;

  /// Its name before it was deleted.
  final String wasCalled;

  /// Whose skill or file it was.
  final String? agentId;

  String get path => p.join(trash, name);

  TrashItem toItem(String home) => TrashItem(
    id: p.relative(path, from: home),
    kind: kind,
    name: kind == TrashKind.agent ? nameOfDeletedAgent(path) : wasCalled,
    deletedAt: deletedAt,
    goneAt: deletedAt.add(keep),
  );
}

/// Everything that can be taken back, latest first.
List<TrashEntry> trashOf(ClawRuntime runtime) => [
  ..._entriesOf(
    p.join(runtime.identity.home, 'agents', trashName),
    TrashKind.agent,
  ),
  for (final agent in runtime.agents.all) ...[
    ..._entriesOf(
      p.join(agent.home, 'skills', trashName),
      TrashKind.skill,
      agentId: agent.id,
    ),
    ..._entriesOf(
      p.join(agent.workspace, trashName),
      TrashKind.file,
      agentId: agent.id,
    ),
  ],
]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));

/// A link in place of the folder was put there by a command in the sandbox, and
/// could lead anywhere.
List<TrashEntry> _entriesOf(String trash, TrashKind kind, {String? agentId}) {
  if (FileSystemEntity.typeSync(trash, followLinks: false) !=
      FileSystemEntityType.directory) {
    return const [];
  }
  return [
    for (final entry in Directory(trash).listSync(followLinks: false))
      if (_entryName.firstMatch(p.basename(entry.path)) case final match?)
        // A lone file is what was left of a skill that could not be read.
        if (kind == TrashKind.file || entry is Directory)
          TrashEntry._(
            trash: trash,
            name: match[0]!,
            kind: kind,
            deletedAt: DateTime.parse(match[1]!),
            wasCalled: match[2]!,
            agentId: agentId,
          ),
  ];
}

/// Deletes a file or folder of an agent and notes where it was. Returns the
/// `TrashItem.id` of it.
Future<String?> deleteFileToTrash(
  ClawRuntime runtime,
  String agentId,
  String path,
) async {
  final agent = _agent(runtime, agentId);
  final trash = p.join(agent.workspace, trashName);
  final before = _namesIn(trash);
  // Moves it before it first waits, so nothing else can be deleted in between.
  final deletion = runtime.files.delete(agentId, path);
  final entry = _note(trash, before, {'from': p.posix.normalize(path)});
  await deletion;
  return idOfEntry(runtime, trash, entry);
}

/// The `TrashItem.id` of the [entry] in [trash].
String? idOfEntry(ClawRuntime runtime, String trash, String? entry) =>
    entry == null
    ? null
    : p.relative(p.join(trash, entry), from: runtime.identity.home);

/// Deletes a skill and notes where it was.
///
/// A skill that came with the app has no folder. It gets one in the trash, so
/// that it can be taken back like the others. Returns the `TrashItem.id`.
Future<String?> removeSkillToTrash(
  ClawRuntime runtime,
  String agentId,
  String name,
) async {
  final agent = _agent(runtime, agentId);
  final skill = _skill(runtime, agentId, name);
  if (skill == null) {
    await runtime.skills.remove(agentId, name);
    return null;
  }
  final root = p.join(agent.home, 'skills');
  final trash = p.join(root, trashName);
  final isBundled = skill.path.isEmpty;
  final text = isBundled ? await runtime.skills.read(agentId, name) : '';
  final note = {
    // Its folder can be called otherwise.
    'name': name,
    'from': isBundled
        ? p.join('custom', name)
        : p.relative(skill.path, from: root),
    // Of the others, the runtime keeps more than that.
    if (isBundled) 'enabled': skill.isEnabled,
  };
  final before = _namesIn(trash);
  if (!isBundled) {
    final removal = runtime.skills.remove(agentId, name);
    final entry = _note(trash, before, note);
    await removal;
    return idOfEntry(runtime, trash, entry);
  }
  final copy = Directory(p.join(trash, _newEntryName(name)))
    ..createSync(recursive: true);
  try {
    File(p.join(copy.path, 'SKILL.md')).writeAsStringSync(text, flush: true);
    _note(trash, before, note);
    await runtime.skills.remove(agentId, name);
  } on Object {
    copy.deleteSync(recursive: true);
    rethrow;
  }
  return idOfEntry(runtime, trash, p.basename(copy.path));
}

String _newEntryName(String name) {
  final stamp = DateTime.now()
      .toUtc()
      .toIso8601String()
      .substring(0, 19)
      .replaceAll(RegExp('[-:]'), '');
  return '${stamp}Z-${randomHex(3)}-$name';
}

/// Puts the entry with this [id] back where it was.
Future<void> restoreFromTrash(ClawRuntime runtime, String id) async {
  final home = runtime.identity.home;
  final entry = trashOf(runtime)
      .where((entry) => p.relative(entry.path, from: home) == id)
      .firstOrNull;
  if (entry == null) {
    throw const Trouble(
      TroubleKind.notFound,
      detail: 'It is not in the trash any more.',
    );
  }
  switch (entry.kind) {
    case TrashKind.agent:
      await restoreAgent(runtime, entry);
    case TrashKind.skill:
      await _restoreSkill(runtime, entry);
    case TrashKind.file:
      await _restoreFile(runtime, entry);
  }
}

Future<void> _restoreFile(ClawRuntime runtime, TrashEntry entry) async {
  final agent = _agent(runtime, entry.agentId!);
  final wanted =
      _notes(entry.trash).object(entry.name)?.str('from') ?? entry.wasCalled;
  // The agent can write into its trash, so the runtime checks this path like
  // any other.
  final from = p.posix.join(trashName, entry.name);
  await runtime.files.move(agent.id, from, _freeName(agent.workspace, wanted));
  _forget(entry);
}

/// [path], or `notes (2).txt` when it is taken.
String _freeName(String root, String path) {
  bool isTaken(String path) =>
      FileSystemEntity.typeSync(p.join(root, path), followLinks: false) !=
      FileSystemEntityType.notFound;
  if (!isTaken(path)) return path;
  final stem = p.posix.withoutExtension(path);
  final extension = p.posix.extension(path);
  for (var n = 2; ; n++) {
    final other = '$stem ($n)$extension';
    if (!isTaken(other)) return other;
  }
}

Future<void> _restoreSkill(ClawRuntime runtime, TrashEntry entry) async {
  final agent = _agent(runtime, entry.agentId!);
  final root = p.join(agent.home, 'skills');
  final notes = _notes(entry.trash).object(entry.name);
  final name = notes?.text('name') ?? entry.wasCalled;
  final place = p.normalize(
    p.join(root, notes?.text('from') ?? p.join('custom', name)),
  );
  final isTaken =
      _skill(runtime, agent.id, name) != null ||
      FileSystemEntity.typeSync(place, followLinks: false) !=
          FileSystemEntityType.notFound;
  if (isTaken || !p.isWithin(root, place)) {
    throw Trouble(
      TroubleKind.refusedByMachine,
      detail: 'There is already a skill "$name".',
    );
  }
  Directory(p.dirname(place)).createSync(recursive: true);
  Directory(entry.path).renameSync(place);
  _forget(entry);
  try {
    await runtime.skills.readmit(agent.id, name);
    if (notes?.boolean('enabled') case final isEnabled?) {
      await runtime.skills.setEnabled(agent.id, name, enabled: isEnabled);
    }
  } on RuntimeRefusal catch (refusal) {
    _log.warning('A skill is back but cannot be read: ${refusal.reason.token}');
  }
}

/// Deletes everything in every trash for good.
Future<void> emptyTrashOf(ClawRuntime runtime) async {
  Object? failure;
  for (final entry in trashOf(runtime)) {
    try {
      await _entityAt(entry.path).delete(recursive: true);
      _forget(entry);
    } on PathNotFoundException {
      // Its 30 days were over at this moment.
    } on FileSystemException catch (error) {
      failure = error;
    }
  }
  if (failure != null) throw troubleOf(failure);
}

FileSystemEntity _entityAt(String path) =>
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      FileSystemEntityType.directory => Directory(path),
      FileSystemEntityType.link => Link(path),
      _ => File(path),
    };

AgentProfile _agent(ClawRuntime runtime, String id) =>
    runtime.agents.find(id) ??
    (throw const Trouble(TroubleKind.notFound, detail: 'No such agent.'));

SkillInfo? _skill(ClawRuntime runtime, String agentId, String name) => runtime
    .skills
    .installed(agentId)
    .where((skill) => skill.name == name)
    .firstOrNull;

// What the runtime does not remember about an entry is in a file beside them.

String _notesIn(String trash) => p.join(trash, '.origins.json');

Set<String> _namesIn(String trash) => {
  if (FileSystemEntity.typeSync(trash, followLinks: false) ==
      FileSystemEntityType.directory)
    for (final entry in Directory(trash).listSync(followLinks: false))
      p.basename(entry.path),
};

JsonMap _notes(String trash) {
  final path = _notesIn(trash);
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.file) {
    return const {};
  }
  return tryDecodeJsonObject(
        utf8.decode(File(path).readAsBytesSync(), allowMalformed: true),
      ) ??
      const {};
}

/// Adds [note] to what came into [trash] since it had only [before], and drops
/// the notes of what is gone. Returns the name of what came.
String? _note(String trash, Set<String> before, JsonMap note) {
  final now = _entriesIn(trash);
  final added = now.difference(before);
  if (added.isEmpty) return null;
  _writeNotes(trash, {
    for (final MapEntry(:key, :value) in _notes(trash).entries)
      if (now.contains(key)) key: value,
    for (final name in added) name: note,
  });
  return added.last;
}

/// The names of everything that was thrown into [trash].
Set<String> _entriesIn(String trash) =>
    _namesIn(trash).where(_entryName.hasMatch).toSet();

/// What [delete] has thrown into [trash]. Null when that is not clear.
Future<String?> newEntryAfter(
  String trash,
  Future<void> Function() delete,
) async {
  final before = _entriesIn(trash);
  await delete();
  final added = _entriesIn(trash).difference(before);
  return added.length == 1 ? added.single : null;
}

void _forget(TrashEntry entry) {
  final notes = _notes(entry.trash);
  if (!notes.containsKey(entry.name)) return;
  _writeNotes(entry.trash, {...notes}..remove(entry.name));
}

/// Losing a note only means that a file comes back to the first folder, so
/// nothing fails because of it.
///
/// Commands of the agent can write into the folder. So the new file must not
/// exist yet, not even as a link, which could lead out of the workspace.
void _writeNotes(String trash, JsonMap notes) {
  final next = File(p.join(trash, '.origins-${randomHex(8)}.new'));
  try {
    next
      ..createSync(exclusive: true)
      ..writeAsStringSync(jsonEncode(notes), flush: true)
      ..renameSync(_notesIn(trash));
  } on FileSystemException catch (error) {
    _log.warning('A place was not noted: ${error.osError?.errorCode}');
  }
}
