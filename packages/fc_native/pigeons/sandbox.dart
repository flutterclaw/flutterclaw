// The Linux sandbox. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/sandbox.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Sandbox.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Sandbox.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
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
    required this.owner,
    required this.command,
    required this.workingDirectory,
    required this.environment,
    required this.mounts,
    required this.stdin,
    required this.timeoutMillis,
    required this.isLogin,
    required this.maxOutputBytes,
    required this.streamsOutput,
    required this.keepsInputOpen,
  });

  String id;

  /// Who runs it. Each owner has a home, a `/tmp` and a `/dev/shm` that no
  /// other sees. The system belongs to all of them.
  String owner;

  /// Script for `bash -c`.
  String command;

  /// Inside of the sandbox. Exit code 126 if it does not exist.
  String? workingDirectory;
  Map<String, String> environment;
  List<SandboxMount> mounts;

  /// What the standard input has at the start. Closed behind it, also when
  /// null, unless [keepsInputOpen].
  Uint8List? stdin;
  int timeoutMillis;
  bool isLogin;

  /// The end of the output is kept.
  int maxOutputBytes;

  /// Whether [SandboxOutput] events are wanted while the command runs.
  bool streamsOutput;

  /// The standard input stays open for [SandboxHostApi.write] until
  /// [SandboxHostApi.closeInput].
  bool keepsInputOpen;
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

  /// Deletes the system image, everything installed in it and what all owners
  /// of commands have.
  @async
  void remove();

  /// Completes when the main process of the command ended, even if it left
  /// others running.
  @async
  SandboxResult run(SandboxCommand command);

  void cancel(String commandId);

  /// Adds to the standard input of a command that [SandboxCommand.keepsInputOpen].
  /// Nothing happens when it is over.
  void write(String commandId, Uint8List bytes);

  /// The command reads the end of its input.
  void closeInput(String commandId);

  /// Ends every command of [owner], also what it left running in the background,
  /// and deletes its home and its temporary files. Can be repeated.
  @async
  void forget(String owner);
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

  /// Of the command.
  String id;
  Uint8List bytes;
}
