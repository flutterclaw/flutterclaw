import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../identity/secret_store.dart';
import 'profile.dart';

/// What the user gave us to get in the first time. Once paired, the gateway's
/// own device token takes over.
@immutable
sealed class GatewayCredential {
  const GatewayCredential();
}

/// The gateway's shared token.
final class SharedToken extends GatewayCredential {
  const SharedToken(this.token);

  final String token;
}

/// The gateway's password.
final class SharedPassword extends GatewayCredential {
  const SharedPassword(this.password);

  final String password;
}

/// The single-use token of a setup code.
final class BootstrapToken extends GatewayCredential {
  const BootstrapToken(this.token);

  final String token;
}

/// The credential and scopes of one connection attempt. A request carries one
/// credential only, because the gateway gives a wrong one precedence over a
/// right one.
@immutable
final class ConnectAuth {
  const ConnectAuth._(
    this.kind, {
    this.secret = '',
    this.scopes = const [],
    this.signedToken = '',
  });

  final ConnectAuthKind kind;
  final String secret;
  final List<String> scopes;

  /// The value that enters the device signature.
  final String signedToken;

  /// The `auth` member of the connect request, or null without a credential.
  JsonMap? toJson() => switch (kind) {
    ConnectAuthKind.none => null,
    ConnectAuthKind.bootstrap => {'bootstrapToken': secret},
    ConnectAuthKind.device => {'deviceToken': secret},
    ConnectAuthKind.shared => {'token': secret},
    ConnectAuthKind.password => {'password': secret},
  };

  /// Chooses what to present.
  ///
  /// A setup code is fresh by definition and wins. Then comes the token of an
  /// earlier pairing, unless it covers less than [wanted] and the user's own
  /// credential can ask for more. A device token alone cannot be widened: the
  /// gateway refuses instead of asking its owner, so the request is narrowed
  /// to what the token grants.
  static ConnectAuth choose({
    required GatewayCredential? credential,
    required DeviceToken? stored,
    required List<String> wanted,
    bool preferStored = false,
  }) {
    if (credential case BootstrapToken(:final token)) {
      return ConnectAuth._(
        ConnectAuthKind.bootstrap,
        secret: token,
        signedToken: token,
        scopes: wanted,
      );
    }
    if (stored != null) {
      final isEnough =
          stored.scopes.isEmpty ||
          OperatorScope.coversAll(stored.scopes, wanted);
      if (isEnough || credential == null || preferStored) {
        return ConnectAuth._(
          ConnectAuthKind.device,
          secret: stored.value,
          signedToken: stored.value,
          scopes: isEnough
              ? wanted
              : [
                  for (final scope in wanted)
                    if (OperatorScope.covers(stored.scopes, scope)) scope,
                ],
        );
      }
    }
    return switch (credential) {
      SharedToken(:final token) => ConnectAuth._(
        ConnectAuthKind.shared,
        secret: token,
        signedToken: token,
        scopes: wanted,
      ),
      SharedPassword(:final password) => ConnectAuth._(
        ConnectAuthKind.password,
        secret: password,
        scopes: wanted,
      ),
      _ => ConnectAuth._(ConnectAuthKind.none, scopes: wanted),
    };
  }
}

enum ConnectAuthKind { none, bootstrap, device, shared, password }
