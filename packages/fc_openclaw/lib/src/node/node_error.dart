import 'package:fc_core/fc_core.dart';

/// Thrown by a command handler to answer with an error.
///
/// The gateway shows agents and people "[code]: [message]", so [message] must
/// not repeat the code.
final class NodeCommandException implements Exception {
  const NodeCommandException(this.code, this.message, {this.details});

  /// Wrong parameters. The agent can correct them and try again.
  const NodeCommandException.invalid(this.message)
    : code = 'INVALID_REQUEST',
      details = null;

  /// The phone cannot do it now, or at all.
  const NodeCommandException.unavailable(this.message)
    : code = 'UNAVAILABLE',
      details = null;

  /// The user has not granted a system permission. [area] is the first word of
  /// the code, such as `CONTACTS` for `CONTACTS_PERMISSION_REQUIRED`.
  ///
  /// The protocol's general code `PERMISSION_MISSING` must not be used: the
  /// gateway turns it into advice about its Mac app.
  NodeCommandException.permission(
    String area,
    this.message, {
    List<String> capabilities = const [],
    NodePermissionState state = NodePermissionState.denied,
  }) : code = '${area}_PERMISSION_REQUIRED',
       details = capabilities.isEmpty
           ? null
           : {'capabilities': capabilities, 'state': state.wire};

  final String code;

  /// English, for the agent.
  final String message;

  /// Which permission is missing. Sent only to gateways that understand it.
  final JsonMap? details;

  @override
  String toString() => '$code: $message';
}

/// Why a permission is missing.
enum NodePermissionState {
  notDetermined('not-determined'),
  denied('denied'),
  disabledInApp('disabled-in-openclaw');

  const NodePermissionState(this.wire);

  final String wire;
}
