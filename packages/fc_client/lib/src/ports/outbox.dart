import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../api/live.dart';
import '../api/timeline.dart';

/// Messages on their way. They are on disk before anything else happens, and
/// leave only when the machine has them.
abstract interface class Outbox {
  /// What is on its way to [chat], in the order in which it will arrive. A
  /// message leaves the list when the machine has confirmed it, or when it was
  /// taken back.
  Live<List<Outgoing>> of(ChatRef chat);

  /// The id a chat got from its machine that began with the temporary one of
  /// [chat]; the same ref once it exists.
  Live<ChatRef> refOf(ChatRef chat);

  /// Chats that nobody but this phone knows, because their first message has
  /// not arrived yet. Each is named as in [refOf], so a chat that exists already
  /// while its message is on its way has its real id.
  Live<List<ChatRef>> unborn(String machineId);

  /// Keeps [message] and sends it as soon as [chat]'s machine can be reached.
  Outgoing add(ChatRef chat, ChatMessage message, {required SendMode mode});

  /// Tries again after [NotSent]. When its trouble has a question, this is the
  /// answer yes to that question, and to no other.
  void resend(String id);

  /// Removes a message that has not left yet, or that is [NotSent]. Null while
  /// it may arrive at any moment: it was handed over, and the machine has
  /// neither confirmed nor refused it.
  Future<ChatMessage?> takeBack(String id);

  /// The connection of a machine came up: goes on with its messages.
  void attach(String machineId, ChatSender sender);

  /// The connection is gone. What was being sent counts as uncertain and is sent
  /// again with the same id later.
  void detach(String machineId);

  void forgetMachine(String machineId);
}

/// The id of a chat that does not exist yet starts with this.
const String unbornPrefix = 'new:';

@immutable
final class Outgoing {
  const Outgoing({
    required this.id,
    required this.chat,
    required this.message,
    required this.mode,
    required this.createdAt,
    required this.state,
  });

  /// Names the message on the machine as well: sending it twice with the same id
  /// has the effect of sending it once.
  final String id;
  final ChatRef chat;
  final ChatMessage message;
  final SendMode mode;
  final DateTime createdAt;

  /// [Sending], [WaitingForMachine] or [NotSent].
  final SendState state;
}

/// Hands messages over to one connected machine, in the words of its protocol.
///
/// Everything can be called again after a lost connection, with the same ids and
/// without a second effect. Failures are `Trouble`s: the outbox waits and tries
/// again after those that pass, and shows the others to the user.
abstract interface class ChatSender {
  /// Creates a chat and returns its id. The same [requestId] always returns the
  /// same chat.
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  });

  /// Brings a file to the machine and returns what [submit] needs to refer to
  /// it, which is kept on disk.
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  });

  /// Completes when the machine has [message] for good, on its disk.
  ///
  /// When the machine wants the user to agree to something first, this throws a
  /// `Trouble` with that question. [agreedTo] is a question the user said yes to
  /// for this message. Anything else has to be asked.
  ///
  /// With [isShared] the answer also goes to the messenger of the chat, see
  /// [ChatMessage.isShared].
  Future<void> submit(
    ChatRef chat, {
    required String id,
    required String text,
    required List<JsonMap> files,
    required SendMode mode,
    bool isShared = false,
    String? agreedTo,
    CancelToken? cancel,
  });
}
