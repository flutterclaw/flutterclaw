import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';

/// What this phone remembers of the machines, so that the app has something to
/// show at once and without a network.
///
/// Reading is fast enough for a frame; writing happens later in the background,
/// in order. Nothing here is the truth: it can be lost and is replaced by what
/// the machine says.
abstract interface class ClientMemory {
  /// Small facts of one machine, such as its agents or its version.
  JsonMap? fact(String machineId, String name);

  void setFact(String machineId, String name, JsonMap? value);

  /// The most recently active chats, those that match the words and flags of
  /// [filter].
  List<ChatSummary> chats(String machineId, ChatFilter filter, {int limit});

  /// Remembers [chats] as they are now, except whether they run or wait for an
  /// answer: only a connected machine knows that. Others stay as they were.
  void saveChats(String machineId, List<ChatSummary> chats);

  /// The chat is no longer in the list, which does not say that it was deleted:
  /// it can be archived elsewhere. Its page, its draft and its unsent messages
  /// stay.
  void forgetRow(ChatRef ref);

  /// The chat was deleted. Messages to it that were not sent go as well.
  void forgetChat(ChatRef ref);

  /// The end of a conversation, as saved with [savePage].
  RememberedPage? page(ChatRef ref);

  /// Remembers the end of a conversation. The rows are those of the protocol,
  /// without large values such as pictures; the memory limits their number and
  /// size and throws away the pages that were not looked at for the longest
  /// time.
  void savePage(ChatRef ref, RememberedPage page);

  /// [chatId] can also be the temporary one of a chat that does not exist yet.
  ChatMessage? draft(ChatRef chat);

  /// Null or an empty message forgets the draft.
  void saveDraft(ChatRef chat, ChatMessage? draft);

  void forgetMachine(String machineId);
}

/// See [ClientMemory.page].
final class RememberedPage {
  const RememberedPage({required this.rows, this.facts = const {}});

  /// From old to new. A remembered row is decoded when it is read for the first
  /// time, so begin at the end if not all of them are needed.
  final List<JsonMap> rows;

  /// Whatever else is needed to show the chat, such as its title and model.
  final JsonMap facts;

  bool isSameAs(RememberedPage? other) =>
      other != null &&
      _sameJson.equals(rows, other.rows) &&
      _sameJson.equals(facts, other.facts);

  static const _sameJson = DeepCollectionEquality();
}
