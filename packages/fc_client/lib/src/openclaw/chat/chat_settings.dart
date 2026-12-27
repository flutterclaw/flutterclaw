/// What was chosen for chats that the gateway does not know yet, by their
/// temporary id. It is applied before the first message is handed over.
final class ChatSettings {
  final Map<String, ({String? model, String? effort})> _chosen = {};

  Iterable<String> get chats => _chosen.keys;

  ({String? model, String? effort})? of(String chatId) => _chosen[chatId];

  void choose(String chatId, {String? model, String? effort}) {
    final old = _chosen[chatId];
    _chosen[chatId] = (
      model: model ?? old?.model,
      effort: effort ?? old?.effort,
    );
  }

  void forget(String chatId) => _chosen.remove(chatId);
}
