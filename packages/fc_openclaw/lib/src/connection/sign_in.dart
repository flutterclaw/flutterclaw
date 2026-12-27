import '../models/hello.dart';
import 'credentials.dart';
import 'session_tokens.dart';

/// Knows what to sign in with: the credential of the user and the token the
/// gateway gave this phone, and which of them still works.
final class SignIn {
  SignIn(this._tokens, this._credential);

  final SessionTokens _tokens;
  GatewayCredential? _credential;

  /// The credential of the current attempt.
  GatewayCredential? _presented;
  bool _preferDeviceToken = false;

  /// Whether the current attempt spends a setup code. Breaking it off could
  /// lose the token that the gateway gives for the code, once.
  bool get spendsSetupCode => _presented is BootstrapToken;

  /// Replaces the credential of the user.
  void use(GatewayCredential credential) {
    _credential = credential;
    _preferDeviceToken = false;
  }

  /// Chooses what to present for the scopes [wanted]. Passes on what the
  /// secret store throws.
  Future<ConnectAuth> choose(List<String> wanted) async {
    final credential = _presented = _credential;
    return ConnectAuth.choose(
      credential: credential,
      stored: await _tokens.read(),
      wanted: wanted,
      preferStored: _preferDeviceToken,
    );
  }

  /// The gateway accepted the attempt and [granted] its tokens.
  Future<void> accepted(GrantedAuth granted) async {
    await _tokens.keep(granted);
    // A setup code works once.
    if (_presented is BootstrapToken) _forgetPresented();
  }

  /// The setup code no longer works. Returns whether there is something else
  /// to try: the code may have worked while its answer got lost, and then the
  /// token of an earlier pairing is still there.
  Future<bool> dropSetupCode() {
    _forgetPresented();
    return _credential != null ? Future.value(true) : _tokens.hasOne();
  }

  /// The device token no longer works. Returns whether there is something else
  /// to try.
  Future<bool> dropDeviceToken() async {
    await _tokens.drop();
    _preferDeviceToken = false;
    return _credential != null;
  }

  /// The credential of the user was refused. Returns whether the device token
  /// is still untried.
  Future<bool> fallBackToDeviceToken() async {
    if (_preferDeviceToken) return _preferDeviceToken = false;
    final hasToken = await _tokens.hasOne();
    // A credential entered meanwhile goes first.
    if (!identical(_credential, _presented)) return true;
    return _preferDeviceToken = hasToken;
  }

  /// Leaves alone what the user entered since the attempt began.
  void _forgetPresented() {
    if (identical(_credential, _presented)) _credential = null;
  }
}
