import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../api/host.dart';
import 'home_builder.dart';
import 'legacy_files.dart';
import 'migration_failure.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';
import 'space_check.dart';

final Logger _log = Logger('fc.migration');

/// Everything the migration needs of version 1.
@immutable
final class LegacySource {
  const LegacySource({
    required this.directory,
    required this.readSecret,
    this.whatsAppDirectory,
  });

  /// `<documents>/flutterclaw`. Nothing in it is ever changed.
  final String directory;

  /// `<documents>/whatsapp-auth`, the link of WhatsApp. It need not exist, and
  /// nothing in it is changed either.
  final String? whatsAppDirectory;

  /// Reads the keychain of version 1 by its literal key, such as
  /// `secret_gateway_token`.
  ///
  /// Null means that there is no such entry, and also that it can never be read
  /// again, as after restoring a backup on another phone. An error means that
  /// the keychain is locked now, and postpones the migration.
  final Future<String?> Function(String key) readSecret;
}

/// Migrations of this isolate that are not done, by their target.
final Map<String, Future<MigrationReport?>> _running = {};

/// Builds the data directory [home] from the data of version 1.
///
/// Returns null when there is nothing to do: [home] exists, or there is no old
/// data. Call it before anything opens [home], and from one isolate only.
///
/// The new directory is made under another name and gets its own at the very end.
/// Until then nothing counts, so the app may die at any point and call this
/// again. A piece of the old data that is damaged is left out and is named in the
/// report. The only error is [MigrationPostponed]: nothing has changed, and a
/// later attempt may succeed.
///
/// [readFreeSpace] tells how many bytes the phone has left for [home], if the
/// platform knows.
Future<MigrationReport?> migrateFromVersion1({
  required LegacySource from,
  required String home,
  required SecretStore secrets,
  void Function(MigrationProgress progress)? onProgress,
  Future<int?> Function()? readFreeSpace,
  Clock clock = const SystemClock(),
}) {
  final target = p.normalize(p.absolute(home));
  final source = p.normalize(p.absolute(from.directory));
  if (source == target || p.isWithin(source, target)) {
    throw ArgumentError.value(home, 'home', 'Is inside the old data');
  }
  return _running[target] ??= _migrate(
    from,
    target,
    secrets,
    Pace(clock, onProgress),
    readFreeSpace,
    clock.now().toUtc(),
  ).whenComplete(() => unawaited(_running.remove(target)));
}

Future<MigrationReport?> _migrate(
  LegacySource from,
  String target,
  SecretStore secrets,
  Pace pace,
  Future<int?> Function()? readFreeSpace,
  DateTime now,
) async {
  final temporary = NewHome.temporaryFor(target);
  try {
    if (_isMade(target)) return null;
    NewHome.discard(temporary);
    pace.report(MigrationStep.preparing, 0);
    final journal = MigrationJournal();
    final files = LegacyFiles.open(
      from.directory,
      onUnreadable: journal.unreadable,
    );
    if (files == null || !_hasData(files)) return null;
    files.requireAccess();
    await requireSpace(files, readFreeSpace, pace);

    final builder = HomeBuilder(
      files: files,
      home: NewHome.create(temporary),
      secrets: SecretTransfer(from.readSecret, journal),
      journal: journal,
      pace: pace,
      now: now,
      whatsAppLink: switch (from.whatsAppDirectory) {
        final directory? => LegacyFiles.open(
          directory,
          onUnreadable: (path) => journal.unreadable('whatsapp-auth/$path'),
        ),
        null => null,
      },
    );
    final report = await builder.build(secrets);
    // An empty directory holds nothing, and not every system renames over it.
    if (Directory(target).existsSync()) Directory(target).deleteSync();
    Directory(temporary).renameSync(target);
    pace.report(MigrationStep.finishing, 1);
    _log.info(
      'Version 1 was brought over: ${report.counts.toJson()}, '
      '${report.notices.length} notices',
    );
    return report;
  } on Object catch (error, stack) {
    final postponed =
        postponementFor(error) ??
        const MigrationPostponed(MigrationObstacle.unexpected);
    _log.severe(
      'The migration was postponed: ${postponed.reason.name} '
      '(${error.runtimeType})',
    );
    _log.fine('Postponed at', null, stack);
    _discardQuietly(temporary);
    Error.throwWithStackTrace(postponed, stack);
  }
}

/// Whether version 2 has its data already.
bool _isMade(String target) =>
    switch (FileSystemEntity.typeSync(target, followLinks: false)) {
      FileSystemEntityType.notFound => false,
      FileSystemEntityType.directory => Directory(
        target,
      ).listSync(followLinks: false).isNotEmpty,
      _ => true,
    };

bool _hasData(LegacyFiles files) =>
    files.isFile('config.json') ||
    files.isFile('config.json.bak') ||
    files.list('workspace').isNotEmpty ||
    files.list('agents').isNotEmpty;

/// What cannot be removed now is removed by the next attempt.
void _discardQuietly(String temporary) {
  try {
    NewHome.discard(temporary);
  } on FileSystemException catch (error) {
    _log.warning(
      'The unfinished copy could not be removed: ${error.osError?.errorCode}',
    );
  }
}
