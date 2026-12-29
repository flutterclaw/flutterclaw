/// The routine that takes the place of the heartbeat of version 1: every now
/// and then the agent does what stands in a document of its workspace.
abstract final class HeartbeatRoutine {
  static const String document = 'HEARTBEAT.md';

  static const String prompt =
      'Read HEARTBEAT.md in the workspace and do what it says, as far as it is '
      'time for it. If there is nothing to do or nothing the user should know, '
      'reply with [SILENT].';
}
