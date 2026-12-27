import 'package:fc_core/fc_core.dart';

/// An agent wants to do something on this phone.
final class DeviceConsentRequest {
  const DeviceConsentRequest({
    required this.sessionId,
    required this.tool,
    required this.summary,
    this.profile,
    this.detail,
  });

  final String sessionId;

  /// The agent; null on older servers.
  final String? profile;

  /// `terminal`, `read_file`, `write_file`, `patch`, `search_files` or
  /// `process_manage`.
  final String tool;

  /// One line, such as `Run a command: ls`.
  final String summary;

  /// The whole command, file content or patch. Show it, with care: it can be
  /// a million characters long.
  final String? detail;
}

enum DeviceConsent { once, forThisChat, refused }

/// Asks the user. When the token is cancelled the server has stopped waiting:
/// take the question away.
typedef AskDeviceConsent = Future<DeviceConsent> Function(
  DeviceConsentRequest request,
  CancelToken cancel,
);
