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
/// Its name starts with the moment. See `Trash` in `fc_runtime`, which also keeps
/// earlier versions of files there, and deletes all of it after [keep].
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
    this.place,
    this.isTaken = false,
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

  /// Where a file was in the workspace, if that is known, and whether there is a
  /// file now.
  final String? place;
  final bool isTaken;

  String get path => p.join(trash, name);

  TrashItem toItem(String home) => TrashItem(
    id: p.relative(path, from: home),
    kind: kind,
    name: switch (kind) {
      TrashKind.agent => nameOfDeletedAgent(path),
      TrashKind.version => place ?? wasCalled,
      TrashKind.skill || TrashKind.file => wasCalled,
    },
    replaces: kind == TrashKind.version && isTaken,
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
    ..._filesOf(agent),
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

/// What was deleted in the workspace of [agent], and what its files said before
/// it changed them.
Iterable<TrashEntry> _filesOf(AgentProfile agent) {
  final trash = p.join(agent.workspace, trashName);
  final entries = _entriesOf(trash, TrashKind.file, agentId: agent.id);
  if (entries.isEmpty) return entries;
  final notes = TrashNotes(trash).read();
  return entries.map((entry) {
    final note = notes.object(entry.name);
    final place = note?.str('from');
    return TrashEntry._(
      trash: trash,
      name: entry.name,
      kind: (note?.flag('version') ?? false)
          ? TrashKind.version
          : TrashKind.file,
      deletedAt: entry.deletedAt,
      wasCalled: entry.wasCalled,
      agentId: agent.id,
      place: place,
      isTaken: place != null && _isFile(p.join(agent.workspace, place)),
    );
  });
}

bool _isFile(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
    FileSystemEntityType.file;

/// Deletes a file or folder of an agent. Returns the `TrashItem.id` of it.
Future<String?> deleteFileToTrash(
  ClawRuntime runtime,
  String agentId,
  String path,
) async {
  final agent = _agent(runtime, agentId);
  final trash = p.join(agent.workspace, trashName);
  final before = _entriesIn(trash);
  // Moves it before it first waits, so nothing else can be deleted in between.
  final deletion = runtime.files.delete(agentId, path);
  final entry = _entriesIn(trash).difference(before).lastOrNull;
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
  final before = _entriesIn(trash);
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
    case TrashKind.file || TrashKind.version:
      await _restoreFile(runtime, entry);
  }
}

Future<void> _restoreFile(ClawRuntime runtime, TrashEntry entry) async {
  final agent = _agent(runtime, entry.agentId!);
  final wanted = entry.place ?? entry.wasCalled;
  // The agent can write into its trash, so the runtime checks this path like
  // any other.
  final from = p.posix.join(trashName, entry.name);
  await runtime.files.move(
    agent.id,
    from,
    entry.kind == TrashKind.version && entry.isTaken
        ? wanted
        : _freeName(agent.workspace, wanted),
    replace: entry.kind == TrashKind.version,
  );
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
  final notes = TrashNotes(entry.trash).read().object(entry.name);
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
  final entries = trashOf(runtime);
  for (final entry in entries) {
    try {
      await _entityAt(entry.path).delete(recursive: true);
    } on PathNotFoundException {
      // Its 30 days were over at this moment.
    } on FileSystemException catch (error) {
      failure = error;
    }
  }
  for (final trash in {for (final entry in entries) entry.trash}) {
    _noting(TrashNotes(trash).tidy);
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

/// Adds [note] to what came into [trash] since it had only [before]. Returns the
/// name of what came.
String? _note(String trash, Set<String> before, JsonMap note) {
  final name = _entriesIn(trash).difference(before).lastOrNull;
  if (name != null) _noting(() => TrashNotes(trash).add(name, note));
  return name;
}

/// The names of everything that was thrown into [trash].
Set<String> _entriesIn(String trash) => {
  if (FileSystemEntity.typeSync(trash, followLinks: false) ==
      FileSystemEntityType.directory)
    for (final entry in Directory(trash).listSync(followLinks: false))
      if (p.basename(entry.path) case final name when _entryName.hasMatch(name))
        name,
};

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

void _forget(TrashEntry entry) =>
    _noting(() => TrashNotes(entry.trash).remove(entry.name));

/// Losing a note only means that something comes back to the first folder, so
/// nothing fails because of it.
void _noting(void Function() change) {
  try {
    change();
  } on FileSystemException catch (error) {
    _log.warning('A place was not noted: ${error.osError?.errorCode}');
  }
}
