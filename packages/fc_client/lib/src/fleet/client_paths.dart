import 'package:path/path.dart' as p;

/// Where the client keeps its things.
final class ClientPaths {
  const ClientPaths({required this.directory, this.passing = const []});

  /// Only for the client. It must survive the end of the app and be left out
  /// of backups to other phones, because the keys do not come along.
  final String directory;

  /// Directories whose files the system may delete at any time: temporary
  /// files, caches, and what pickers and share sheets hand out.
  final List<String> passing;

  String get database => p.join(directory, 'client.db');

  String get outbox => p.join(directory, 'outbox');
}
