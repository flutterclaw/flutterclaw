import '../server/request.dart';
import 'api_error.dart';
import 'session_routes.dart';

/// `X-Hermes-Session-Id` and `X-Hermes-Session-Key`: which conversation a
/// request belongs to, and the answer says it back.
final class SessionHeaders {
  const SessionHeaders({this.id, this.key});

  factory SessionHeaders.of(GatewayRequest request) {
    final id = request.header('x-hermes-session-id')?.trim();
    final key = request.header('x-hermes-session-key')?.trim();
    if (id != null && id.isNotEmpty) requireSessionName(id);
    if (key != null && key.length > 256) {
      throw const ApiError(400, 'Session key too long');
    }
    return SessionHeaders(
      id: id == null || id.isEmpty ? null : id,
      key: key == null || key.isEmpty ? null : key,
    );
  }

  /// The conversation the client names, if it does.
  final String? id;

  /// The long-term scope the client names. It is said back, and keeps the
  /// conversations apart that have no name.
  final String? key;

  Map<String, String> reply(String sessionId) => {
    'x-hermes-session-id': sessionId,
    'x-hermes-session-key': ?key,
  };
}
