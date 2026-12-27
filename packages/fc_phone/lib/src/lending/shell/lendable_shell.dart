import 'package:fc_runtime/fc_runtime.dart' show ShellExecutor;

/// The Linux sandbox of this phone, as far as it can be lent.
final class LendableShell {
  const LendableShell({
    required this.executor,
    required this.directory,
    this.systemName = 'Linux',
  });

  final ShellExecutor executor;

  /// Directory of the app for the files of borrowers, as an absolute path
  /// without links. Each agent gets one of its own two levels below, and
  /// commands see nothing else of the app.
  final String directory;

  /// The system in the sandbox, such as `Alpine Linux v3.21`.
  final String systemName;
}
