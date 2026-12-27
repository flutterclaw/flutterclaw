import 'package:flutter/foundation.dart' show immutable;

/// Where the agents of this phone keep their things.
@immutable
final class PhoneFiles {
  const PhoneFiles({
    required this.home,
    required this.cache,
    required this.exports,
  });

  /// Everything the agents know. Its neighbors with the same beginning are for
  /// short moments and belong to this directory as well.
  final String home;

  /// For what can be downloaded again.
  final String cache;

  /// For backups on their way to where the user wants them. Emptied at every
  /// start and before every backup.
  final String exports;

  /// Exists while everything is being deleted.
  String get erasing => '$home.erasing';

  /// A backup that is being unpacked.
  String get incoming => '$home.incoming';

  /// A backup that is unpacked and becomes [home] at the next start.
  String get restored => '$home.restored';

  /// What was in [home] before.
  String get replaced => '$home.replaced';

  /// The database, copied for a backup.
  String get snapshot => '$home.snapshot';

  /// Exists when the user has begun without the data of version 1, because it
  /// could not be moved in.
  String get withoutOld => '$home.without-version-1';

  /// Where the data of version 1 is put together, for [home] and for [incoming].
  /// Something is left there only when the app ended meanwhile.
  List<String> get unfinishedMoves => [
    for (final target in [home, incoming]) '$target.from-version-1',
  ];

  /// Names of the secrets, without the secrets.
  String get secretNames => '$home.secret-names.json';
}
