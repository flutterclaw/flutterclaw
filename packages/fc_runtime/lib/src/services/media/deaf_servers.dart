import 'package:fc_llm/fc_llm.dart';

/// Servers of the user that have said that they cannot write down recordings,
/// so that they are not sent every voice note to refuse it. A new key, another
/// address or a new start of the app gives them another chance.
final class DeafServers {
  final Set<(String, Uri)> _known = {};

  bool contains(String provider, Uri address) =>
      _known.contains((provider, address));

  void add(String provider, Uri address) => _known.add((provider, address));

  void forget(String provider) =>
      _known.removeWhere((server) => server.$1 == provider);

  /// Whether [error] is about the server and not about this recording or this
  /// moment.
  static bool isMeantBy(LlmException error) =>
      const {404, 405, 501}.contains(error.status) ||
      error.failure == LlmFailure.modelNotFound ||
      // LM Studio answers an unknown address with 200 and an error in it.
      error.failure == LlmFailure.incompleteResponse;
}
