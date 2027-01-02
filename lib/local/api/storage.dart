import 'package:fc_client/fc_client.dart' show Live, Trouble;
import 'package:fc_runtime/fc_runtime.dart' show DataState, UsageRow;

export 'package:fc_runtime/fc_runtime.dart'
    show DamagedCopy, DataState, UsageRow;

/// The space the app takes, copies of the data, and what the agents consumed.
abstract interface class Storage {
  /// Whether the agents can store what happens, and the database that could not
  /// be read and was set aside, if there is one.
  Live<DataState> get data;

  /// Finds out whether there is space again. [data] has the answer as well.
  Future<DataState> lookForSpace();

  /// Deletes the file of [DataState.damagedCopy].
  Future<void> deleteDamagedCopy();

  Future<StorageFacts> facts();

  /// Things that were deleted or changed and can still be taken back.
  Future<List<TrashItem>> trash();
  Future<void> restore(String trashId);
  Future<void> emptyTrash();

  /// Writes chats, agents, settings and files to one file and returns its path.
  /// Without keys, unless there is a [password], which then encrypts all of it.
  /// The agents go on working meanwhile.
  Stream<StorageProgress> backUp({String? password});

  /// Whether the backup at [path] opens only with its password.
  Future<bool> needsPassword(String path);

  /// Replaces everything with a backup. The agents start again with it before
  /// the stream ends. `Trouble.reason` names a [BackupLock] when the password is
  /// what is wrong.
  Stream<StorageProgress> bringBack(String path, {String? password});

  /// Replaces everything with the data of version 1, which could not be moved in
  /// before. The agents start again with it before the stream ends. When it fails
  /// again, nothing has changed.
  Stream<StorageProgress> moveInOldVersion();

  /// Until when it is better to keep what version 1 has left behind, in case
  /// something was not moved. Null when nothing is left, and while it has not been
  /// moved in at all.
  Live<DateTime?> get oldVersionKeptUntil;

  /// Deletes what version 1 has left behind. False when the saved sign-ins of its
  /// browser are still there, because they could not be taken over.
  Future<bool> deleteOldVersion();

  /// Deletes all agents, chats, keys and settings of this phone.
  Future<void> eraseEverything();

  /// Tokens and costs by day, newest first.
  Future<List<UsageRow>> usage({required DateTime since, String? agentId});
}

/// Why a password does not open a backup.
enum BackupLock {
  /// It is encrypted, and there was no password.
  passwordMissing,

  /// Another password has encrypted it.
  passwordWrong;

  static BackupLock? of(Trouble trouble) =>
      values.asNameMap()[trouble.reason ?? ''];
}

final class StorageFacts {
  const StorageFacts({
    required this.chats,
    required this.files,
    required this.media,
    required this.linux,
    required this.trash,
    this.oldVersion,
    this.isOldVersionWaiting = false,
    this.hasOldWhatsAppLink = false,
  });

  /// All in bytes.
  final int chats;
  final int files;
  final int media;
  final int linux;
  final int trash;

  /// What version 1 has left behind, or null.
  final int? oldVersion;

  /// It has not been moved in, see [Storage.moveInOldVersion].
  final bool isOldVersionWaiting;

  /// [oldVersion] includes the keys of the link of WhatsApp of version 1.
  final bool hasOldWhatsAppLink;

  int get total => chats + files + media + linux + trash + (oldVersion ?? 0);
}

enum TrashKind {
  /// With everything it had.
  agent,
  skill,
  file,

  /// What a file said before an agent changed it. Nothing was deleted.
  version,
}

final class TrashItem {
  const TrashItem({
    required this.id,
    required this.kind,
    required this.name,
    required this.deletedAt,
    required this.goneAt,
    this.replaces = false,
  });

  final String id;
  final TrashKind kind;

  /// Of a [TrashKind.version], the path of the file.
  final String name;

  /// Of a [TrashKind.version], when the file was changed.
  final DateTime deletedAt;

  /// When it is deleted for good.
  final DateTime goneAt;

  /// Whether a file is in its place, which goes to the trash when this is
  /// restored.
  final bool replaces;
}

final class StorageProgress {
  const StorageProgress(this.done, {this.path, this.hasDamagedChats = false});

  /// From 0 to 1.
  final double done;

  /// The file, once it is complete.
  final String? path;

  /// The chats and routines of this phone are damaged. The backup begins with
  /// none and has the damaged file beside them, like a phone that set it aside.
  final bool hasDamagedChats;
}
