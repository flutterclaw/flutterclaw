// The Linux sandbox. Android only. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/sandbox.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Sandbox.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'SandboxError',
      includeErrorClass: false,
    ),
  ),
)
enum SandboxPhase {
  /// This build has none.
  unsupported,
  missing,
  installing,
  ready,

  /// Works, but a newer system image exists.
  outdated,

  /// Installed and damaged; must be installed again.
  broken,
}

class SandboxStatus {
  SandboxStatus({
    required this.phase,
    required this.version,
    required this.bytesOnDisk,
    required this.downloadBytes,
    required this.backgroundJobs,
  });

  SandboxPhase phase;
  String? version;
  int bytesOnDisk;

  /// Size of what an installation would download.
  int downloadBytes;

  /// Commands that ended while something they started still runs.
  int backgroundJobs;
}

/// A directory of the app that commands can see. Links that lead out of it do
/// not work inside of the sandbox.
class SandboxMount {
  SandboxMount({required this.hostPath, required this.guestPath});

  String hostPath;
  String guestPath;
}

class SandboxCommand {
  SandboxCommand({
    required this.id,
    required this.command,
    required this.workingDirectory,
    required this.environment,
    required this.mounts,
    required this.stdin,
    required this.timeoutMillis,
    required this.isLogin,
    required this.maxOutputBytes,
    required this.streamsOutput,
  });

  String id;

  /// Script for `bash -c`.
  String command;

  /// Inside of the sandbox. Exit code 126 if it does not exist.
  String? workingDirectory;
  Map<String, String> environment;
  List<SandboxMount> mounts;

  /// Always closed after writing, also when null.
  Uint8List? stdin;
  int timeoutMillis;
  bool isLogin;

  /// The end of the output is kept.
  int maxOutputBytes;

  /// Whether [SandboxOutput] events are wanted while the command runs.
  bool streamsOutput;
}

class SandboxResult {
  SandboxResult({
    required this.output,
    required this.exitCode,
    required this.wasTruncated,
  });

  /// stdout and stderr interleaved.
  Uint8List output;

  /// 124 after a timeout, 130 after a cancellation, 127 if it did not start.
  int exitCode;
  bool wasTruncated;
}

@HostApi()
abstract class SandboxHostApi {
  Stream<SandboxEvent> events();

  @async
  SandboxStatus status();

  /// Downloads, verifies and unpacks the system image. Progress comes as events.
  /// Resumes a download that was interrupted.
  @async
  void install();

  void cancelInstall();

  /// Deletes the system image and everything installed in it.
  @async
  void remove();

  /// Completes when the main process of the command ended, even if it left
  /// others running.
  @async
  SandboxResult run(SandboxCommand command);

  void cancel(String commandId);

  /// Ends everything that still runs in the background.
  void stopBackgroundJobs();

  /// Opens an interactive shell. Its output comes as events.
  @async
  void openTerminal(
    String id,
    int columns,
    int rows,
    List<SandboxMount> mounts,
  );

  void writeTerminal(String id, Uint8List bytes);

  void resizeTerminal(String id, int columns, int rows);

  void closeTerminal(String id);
}

sealed class SandboxEvent {}

class SandboxInstallProgress extends SandboxEvent {
  SandboxInstallProgress(this.stage, this.done, this.total);

  /// `download`, `verify` or `unpack`.
  String stage;
  int done;
  int total;
}

class SandboxChanged extends SandboxEvent {
  SandboxChanged(this.status);

  SandboxStatus status;
}

class SandboxOutput extends SandboxEvent {
  SandboxOutput(this.id, this.bytes);

  /// Of the command or the terminal.
  String id;
  Uint8List bytes;
}

class SandboxTerminalClosed extends SandboxEvent {
  SandboxTerminalClosed(this.id, this.exitCode);

  String id;
  int exitCode;
}
