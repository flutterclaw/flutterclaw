import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Why the migration has to wait.
enum MigrationObstacle {
  /// The phone has too little space for a second copy of the data.
  storageFull,

  /// Files cannot be read or written, for example before the first unlock.
  noPermission,

  /// The keychain is locked or does not answer.
  keychainUnavailable,

  /// The storage failed in another way.
  storageUnavailable,

  /// A mistake in the migration itself. The log has its type.
  unexpected,
}

/// The migration could not finish and left nothing behind. The data of version 1
/// is as it was, and trying again later may work.
final class MigrationPostponed implements Exception {
  const MigrationPostponed(this.reason, {this.missingBytes});

  final MigrationObstacle reason;

  /// How much space has to be freed, when that is known.
  final int? missingBytes;

  @override
  String toString() => 'MigrationPostponed: ${reason.name}';
}

/// The postponement [error] stands for, or null when the storage is not to
/// blame. Reading the old data never gets here: whoever reads it deals with
/// damage on the spot.
MigrationPostponed? postponementFor(Object error) => switch (error) {
  final MigrationPostponed postponed => postponed,
  final FileSystemException error => MigrationPostponed(
    switch (error.osError?.errorCode) {
      28 || 69 || 122 => MigrationObstacle.storageFull,
      1 || 13 || 30 => MigrationObstacle.noPermission,
      _ => MigrationObstacle.storageUnavailable,
    },
  ),
  // Any other code is about a statement and its values, not about the storage.
  final SqliteException error => switch (error.resultCode) {
    13 => const MigrationPostponed(MigrationObstacle.storageFull),
    3 || 8 || 23 => const MigrationPostponed(MigrationObstacle.noPermission),
    5 ||
    6 ||
    7 ||
    10 ||
    11 ||
    14 ||
    15 ||
    26 => const MigrationPostponed(MigrationObstacle.storageUnavailable),
    _ => null,
  },
  _ => null,
};
