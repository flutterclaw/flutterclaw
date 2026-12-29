import 'chat_address.dart';

/// A conversation that is in `state.db` now.
typedef ImportedChat = ({
  String sessionId,
  String legacyKey,
  ChatAddress address,
  DateTime startedAt,
  DateTime endedAt,
  bool isListed,

  /// Whether it was started anew and nobody has written since.
  bool isEmpty,
});

/// What became of one file.
typedef ChatOutcome = ({
  ImportedChat? chat,
  int messages,
  int lostLines,
  int lostMedia,
});
