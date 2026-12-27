import 'package:meta/meta.dart';

import '../../auth/client_record.dart';
import '../../auth/setup_codes.dart';
import 'scopes.dart';

/// What let a client in.
enum AuthMethod {
  token('token'),
  password('password'),
  deviceToken('device-token'),
  setupCode('bootstrap-token');

  const AuthMethod(this.word);

  /// On the wire.
  final String word;
}

/// A client that may come in.
@immutable
final class AdmittedClient {
  const AdmittedClient({
    required this.caller,
    required this.method,
    required this.scopes,
    this.deviceToken,
    this.issuedAt,
    this.operatorToken,
    this.operatorScopes = const [],
    this.setupCode,
  });

  final Caller caller;
  final AuthMethod method;
  final ScopeSet scopes;

  /// For the next connections of the device in this role.
  final String? deviceToken;

  /// Null when [deviceToken] is the one the client came with.
  final DateTime? issuedAt;

  /// A setup code also lets the device in as an operator.
  final String? operatorToken;
  final List<String> operatorScopes;
  final SetupCode? setupCode;
}
