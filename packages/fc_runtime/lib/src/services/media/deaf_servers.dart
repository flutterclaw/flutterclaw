import 'package:fc_llm/fc_llm.dart';

/// Servers of the user that have said that they cannot write down recordings,
/// so that they are not sent every voice note to refuse it. A new key, another
/// address or a new start of the app gives them another chance. One that could
/// not be reached, such as a server at home, is left out for a while only.
///
/// What is noted counts for one model: another name, which the user or the list
/// of the server brings, may be the right one.
final class DeafServers {
  static const Duration _pause = Duration(minutes: 10);

  final Set<(ModelRef, Uri)> _known = {};
  final Map<(ModelRef, Uri), ({DateTime at, bool isMetered})> _away = {};

  /// Whether the server is not to be asked now. After a change between
  /// mobile data and Wi-Fi, as when coming home, one that was away may be there.
  bool isLeftOut(
    ModelRef model,
    Uri address, {
    required DateTime now,
    required bool isMetered,
  }) {
    if (_known.contains((model, address))) return true;
    final away = _away[(model, address)];
    return away != null &&
        away.isMetered == isMetered &&
        // A clock that was set back must not leave it out for long.
        now.difference(away.at).abs() < _pause;
  }

  void add(ModelRef model, Uri address) => _known.add((model, address));

  void addAway(
    ModelRef model,
    Uri address, {
    required DateTime now,
    required bool isMetered,
  }) => _away[(model, address)] = (at: now, isMetered: isMetered);

  void forget(String provider) {
    _known.removeWhere((server) => server.$1.provider == provider);
    _away.removeWhere((server, _) => server.$1.provider == provider);
  }

  /// Whether the server has no address for recordings at all.
  static bool isWithoutEars(LlmException error) =>
      const {404, 405, 501}.contains(error.status);

  /// Whether [error] is about the server and not about this recording or this
  /// moment.
  static bool isMeantBy(LlmException error) =>
      isWithoutEars(error) ||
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
