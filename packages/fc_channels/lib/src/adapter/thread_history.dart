import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'channel_event.dart';

/// A message that was in a thread before the agent was addressed there.
@immutable
final class EarlierMessage {
  const EarlierMessage({
    required this.id,
    required this.text,
    this.sender,
    this.hasWordsOfOthers = false,
  });

  /// What a person wrote.
  EarlierMessage.from(MessageReceived message)
    : this(
        id: message.messageId ?? message.id,
        sender: message.sender,
        text: [
          message.shownText,
          for (final file in message.files) '[file: ${file.name}]',
        ].where((part) => part.isNotEmpty).join('\n'),
        hasWordsOfOthers:
            message.forwarded.isNotEmpty || message.files.isNotEmpty,
      );

  /// The one that a reply would name.
  final String id;
  final String text;

  /// Null when the account of the agent wrote it.
  final SenderRef? sender;

  /// Whether [text] can hold what somebody else than [sender] wrote.
  final bool hasWordsOfOthers;
}

/// A messenger that can be asked what stands in a thread. An adapter that can do
/// it implements this as well.
abstract interface class ReadsThreads {
  /// What was written in the thread of [message] before it, oldest first: the
  /// message the thread hangs on, if there is one, and the latest others.
  ///
  /// Throws a [ChannelProblem] when it cannot be found out now. It does not wait
  /// for a rate limit, because the answer waits for it.
  Future<List<EarlierMessage>> earlierThan(
    MessageReceived message, {
    required CancelToken cancel,
  });
}
