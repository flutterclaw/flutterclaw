import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../shared/markdown_split.dart';
import '../shared/send_trouble.dart';
import '../shared/signs.dart';
import 'slack_sender.dart';
import 'slack_signs.dart';
import 'slack_text.dart';
import 'slack_writes.dart';

/// Reactions, corrections and deletions. Doing one of them twice changes nothing.
final class SlackChanges {
  SlackChanges(this._writes, this._phrases);

  static final _time = RegExp(r'^\d+\.\d+$');
  static final _file = RegExp(r'^F[A-Z0-9]+$');

  final SlackWrites _writes;
  final PhrasesNow _phrases;

  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) async {
    final change = message.change!;
    final channel = message.target.chatId;
    final isDelete = change.act == MessageAct.delete;
    // What went out through the address of a slash command has no id.
    if (!change.ids.every(
      (id) => _time.hasMatch(id) || isDelete && _file.hasMatch(id),
    )) {
      return _refused(SendTrouble.notThere);
    }
    try {
      switch (change.act) {
        case MessageAct.react:
          return await _react(channel, change, cancel);
        case MessageAct.edit:
          final parts = splitMarkdown(
            withoutBroadcasts(message.text),
            slackMarkdownLimit,
          );
          if (parts.length != 1) {
            return _refused(
              parts.isEmpty ? SendTrouble.empty : SendTrouble.tooLongForOne,
            );
          }
          final isDone = await _writes.update(
            channel,
            change.ids.single,
            markdown: parts.single,
            cancel: cancel,
          );
          return isDone
              ? SendSucceeded(change.ids)
              : _refused(SendTrouble.tooLate);
        case MessageAct.delete:
          for (final id in change.ids) {
            _file.hasMatch(id)
                ? await _writes.deleteFile(id, cancel: cancel)
                : await _writes.delete(channel, id, cancel: cancel);
          }
          return SendSucceeded(change.ids);
      }
    } on SlackWriteFailed catch (failure) {
      // The owner may add the right later, but a sign is not worth waiting for.
      return failure.code == 'missing_scope'
          ? _refused(SendTrouble.permissionMissing)
          : failure.outcome;
    }
  }

  /// Signs of one person add up on Slack, and the agent shows one at a time.
  Future<SendOutcome> _react(
    String channel,
    MessageChange change,
    CancelToken cancel,
  ) async {
    final id = change.ids.single;
    final MessageChange(:sign, :previous) = change;
    final name = sign.isEmpty ? null : slackNameOf(sign);
    if (sign.isNotEmpty && name == null) {
      return SendRefused(
        SendTrouble.otherSigns.words(_phrases(), details: slackSigns.join(' ')),
      );
    }
    if (name != null) {
      try {
        await _writes.react(channel, id, name, cancel: cancel);
      } on SlackWriteFailed catch (failure) {
        if (failure.code != 'already_reacted') rethrow;
      }
    }
    final old = previous ?? (name == null ? seenSign : null);
    final oldName = old == null ? null : slackNameOf(old);
    if (oldName != null && oldName != name) {
      await _writes.unreact(channel, id, oldName, cancel: cancel);
    }
    return SendSucceeded([if (sign.isNotEmpty) sign]);
  }

  SendRefused _refused(SendTrouble trouble) =>
      SendRefused(trouble.words(_phrases()));
}
