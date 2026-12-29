import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../shared/markdown_split.dart';
import '../shared/send_trouble.dart';
import '../shared/signs.dart';
import 'discord_sender.dart';
import 'discord_writes.dart';

/// Reactions, corrections and deletions. Doing one of them twice changes nothing.
final class DiscordChanges {
  DiscordChanges(this._writes, this._phrases);

  static final _snowflake = RegExp(r'^\d+$');

  final DiscordWrites _writes;
  final PhrasesNow _phrases;

  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) async {
    final change = message.change!;
    // A command is no message that anybody could mark.
    if (!change.ids.every(_snowflake.hasMatch)) {
      return SendRefused(SendTrouble.notThere.words(_phrases()));
    }
    final channel = message.target.threadId ?? message.target.chatId;
    try {
      switch (change.act) {
        case MessageAct.react:
          return await _react(channel, change, cancel);
        case MessageAct.edit:
          final parts = splitMarkdown(message.text, discordMessageLimit);
          if (parts.length != 1) {
            return SendRefused(
              (parts.isEmpty ? SendTrouble.empty : SendTrouble.tooLongForOne)
                  .words(_phrases()),
            );
          }
          final isDone = await _writes.edit(
            channel,
            change.ids.single,
            parts.single,
            cancel: cancel,
          );
          return isDone
              ? SendSucceeded(change.ids)
              : SendRefused(SendTrouble.tooLate.words(_phrases()));
        case MessageAct.delete:
          for (final id in change.ids) {
            await _writes.delete(channel, id, cancel: cancel);
          }
          return SendSucceeded(change.ids);
      }
    } on DiscordWriteFailed catch (failure) {
      return failure.outcome;
    }
  }

  /// Signs of one person add up on Discord, and the agent shows one at a time.
  Future<SendOutcome> _react(
    String channel,
    MessageChange change,
    CancelToken cancel,
  ) async {
    final MessageChange(:previous) = change;
    final id = change.ids.single;
    final sign = change.sign.trim();
    final old = sign.isEmpty ? previous ?? seenSign : previous;
    if (sign.isNotEmpty) {
      await _writes.react(channel, id, sign, cancel: cancel);
    }
    if (old != null && !_isSame(old, sign)) {
      await _writes.react(channel, id, old, isThere: false, cancel: cancel);
    }
    return SendSucceeded([if (sign.isNotEmpty) sign]);
  }

  /// With and without the mark that asks for color it is one reaction.
  static bool _isSame(String a, String b) =>
      a.replaceAll('\u{FE0F}', '') == b.replaceAll('\u{FE0F}', '');
}
