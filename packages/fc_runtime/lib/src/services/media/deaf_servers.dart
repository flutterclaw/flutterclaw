import 'package:fc_llm/fc_llm.dart';

/// Servers of the user that have said that they cannot write down recordings,
/// so that they are not sent every voice note to refuse it. A new key, another
/// address or a new start of the app gives them another chance. One that could
/// not be reached, such as a server at home, is left out for a while only.
final class DeafServers {
  static const Duration _pause = Duration(minutes: 10);

  final Set<(String, Uri)> _known = {};
  final Map<(String, Uri), ({DateTime at, bool isMetered})> _away = {};

  /// Whether the server is not to be asked now. After a change between
  /// mobile data and Wi-Fi, as when coming home, one that was away may be there.
  bool isLeftOut(
    String provider,
    Uri address, {
    required DateTime now,
    required bool isMetered,
  }) {
    if (_known.contains((provider, address))) return true;
    final away = _away[(provider, address)];
    return away != null &&
        away.isMetered == isMetered &&
        // A clock that was set back must not leave it out for long.
        now.difference(away.at).abs() < _pause;
  }

  void add(String provider, Uri address) => _known.add((provider, address));

  void addAway(
    String provider,
    Uri address, {
    required DateTime now,
    required bool isMetered,
  }) => _away[(provider, address)] = (at: now, isMetered: isMetered);

  void forget(String provider) {
    _known.removeWhere((server) => server.$1 == provider);
    _away.removeWhere((server, _) => server.$1 == provider);
  }

  /// Whether [error] is about the server and not about this recording or this
  /// moment.
  static bool isMeantBy(LlmException error) =>
      const {404, 405, 501}.contains(error.status) ||
      _refusals.contains(error.failure) ||
      // LM Studio answers an unknown address with 200 and an error in it.
      error.failure == LlmFailure.incompleteResponse;

  /// Whether nothing answered at the address.
  static bool isAway(LlmException error) =>
      error.status == null &&
      (error.failure == LlmFailure.timeout ||
          error.failure == LlmFailure.network);

  /// The key is good for conversations, as far as anybody knows, but not for
  /// this.
  static const Set<LlmFailure> _refusals = {
    LlmFailure.modelNotFound,
    LlmFailure.modelEntitlement,
    LlmFailure.auth,
    LlmFailure.authPermanent,
    LlmFailure.keyRestricted,
    LlmFailure.billing,
  };
}
