import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../api/mail.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/media/mime_sniffer.dart';
import '../files/workspace_files.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'mail_ids.dart';
import 'mail_reader.dart' show openFolder;
import 'mail_words.dart';
import 'written_letter.dart';

/// Who an email goes to, read once for the card and for sending.
typedef MailPeople = ({
  List<MailAddress> to,
  List<MailAddress> cc,
  List<MailAddress> bcc,
});

/// The people in [arguments], exactly as they are going to get it.
MailPeople peopleOf(JsonMap arguments) {
  List<MailAddress> read(String name) => [
    for (final text in arguments.strings(name)) ...parseAddresses(text),
  ];
  return (to: read('to'), cc: read('cc'), bcc: read('bcc'));
}

/// Sends an email, once.
final class MailSender {
  MailSender(this._kernel);

  static const int maxFiles = 10;
  static const int _maxPeople = 50;

  /// Services take 25 MB, and files grow by a third on the way.
  static const int _maxFileBytes = 18 * 1024 * 1024;

  final Kernel _kernel;

  Future<ToolResult> send(
    MailAccount account,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final (:to, :cc, :bcc) = _checked(peopleOf(arguments));
    final subject = arguments.str('subject')?.trim() ?? '';
    final letter = WrittenLetter.of(arguments);
    final files = _filesOf(arguments, context);
    if (arguments.flag('html') && letter.html == null) {
      throw const ToolFailure(
        'The HTML is too long: at most ${WrittenLetter.maxHtml} characters.',
      );
    }
    if (letter.text.trim().isEmpty &&
        letter.addresses.isEmpty &&
        files.isEmpty) {
      throw const ToolFailure('The body is empty.');
    }
    final answered = switch (arguments.text('reply_to')) {
      final id? => await _original(account, MailId.parse(id), context.cancel),
      null => null,
    };
    final original = answered?.head.headers;
    final draft = MailDraft(
      from: MailAddress(account.address, account.name),
      to: to,
      cc: cc,
      bcc: bcc,
      subject: subject,
      text: letter.text,
      html: letter.html,
      files: files,
      date: _kernel.now,
      messageId:
          '<${newUuidHex()}@${account.address.split('@').last.toLowerCase()}>',
      inReplyTo: original?.messageId,
      references: original == null ? const [] : _threadOf(original),
    );
    final source = draft.build();
    context.cancel.throwIfCancelled();
    try {
      await _kernel.mail.send(
        account,
        context.cancel,
        (session) => session.send(
          from: account.address,
          recipients: draft.recipients,
          message: source,
        ),
      );
    } on MailFailure catch (failure) {
      final keepsSent = account.provider?.keepsSent ?? false;
      if (!failure.isUnknown) throw mailFailure(failure, account);
      if (!keepsSent || !await _isInSent(account, draft.messageId)) {
        throw const ToolFailure(
          'The connection ended just as the email was handed over. Nobody '
          'knows whether it was sent. Do not send it again. Tell the user, who '
          'can ask whoever it was for.',
          wasExecuted: true,
        );
      }
    }
    final note = await _finish(account, draft, source, answered?.id);
    final people = oneLine(draft.recipients.join(', '), 500);
    return ToolResult(
      text: 'The email to $people was sent. Do not send it again.$note',
      summary: context.say('Email to {name}', {'name': people}),
      data: {'to': draft.recipients},
    );
  }

  static MailPeople _checked(MailPeople people) {
    final all = [...people.to, ...people.cc, ...people.bcc];
    if (all.isEmpty) throw const ToolFailure('An address in "to" is missing.');
    if (all.length > _maxPeople) {
      throw const ToolFailure('At most $_maxPeople people at a time.');
    }
    for (final one in all) {
      if (!MailAddress.isUsable(one.address)) {
        throw ToolFailure(
          '"${oneLine('$one', 200)}" is not an email address. Do not guess '
          'one: ask the user, or look for it in their contacts or emails.',
        );
      }
    }
    return people;
  }

  static List<DraftFile> _filesOf(JsonMap arguments, ToolContext context) {
    final paths = arguments.strings('attachments');
    if (paths.length > maxFiles) {
      throw const ToolFailure('At most $maxFiles files at a time.');
    }
    final files = WorkspaceFiles(context);
    var left = _maxFileBytes;
    return [
      for (final path in paths)
        () {
          final resolved = files.resolve(path);
          if (!files.exists(resolved)) {
            throw ToolFailure('$path does not exist.');
          }
          final bytes = files.read(resolved, maxBytes: _maxFileBytes);
          left -= bytes.length;
          if (left < 0) {
            throw ToolFailure(
              'The files are too large for an email: at most '
              '${formatBytes(_maxFileBytes)} together.',
            );
          }
          final name = files.relative(resolved).split('/').last;
          return (
            name: name,
            mimeType: sniffMimeType(
              Uint8List.sublistView(bytes, 0, min(bytes.length, 512)),
              declared: '',
              name: name,
            ),
            bytes: bytes,
          );
        }(),
    ];
  }

  Future<({MailId id, MailHead head})> _original(
    MailAccount account,
    MailId id,
    CancelToken cancel,
  ) async {
    if (id.account != account.id) {
      throw const ToolFailure(
        'The email you answer is in another account. Send it from that one.',
      );
    }
    try {
      final head = await _kernel.mail.read(account, cancel, (session) async {
        await openFolder(session, id);
        return (await session.heads([id.uid])).firstOrNull;
      });
      if (head != null) return (id: id, head: head);
    } on MailFailure catch (failure) {
      throw mailFailure(failure, account);
    }
    throw const ToolFailure(
      'The email you answer is not there any more. Search again, or send it '
      'without reply_to.',
    );
  }

  /// The ids that keep a conversation together (RFC 5322, 3.6.4). Of a very long
  /// one the beginning and the end are enough.
  static List<String> _threadOf(MailHeaders original) {
    final earlier = original.ids('references');
    final known = earlier.isEmpty ? original.ids('in-reply-to') : earlier;
    final all = {...known, ?original.messageId}.toList();
    return all.length <= 20
        ? all
        : [all.first, ...all.sublist(all.length - 19)];
  }

  static const Duration _afterwards = Duration(seconds: 30);

  /// Puts a copy into "Sent" where the service does not, and marks the message
  /// that was answered. The email is on its way, so nothing here fails the
  /// call. Returns what the agent should know.
  Future<String> _finish(
    MailAccount account,
    MailDraft draft,
    Uint8List source,
    MailId? answered,
  ) async {
    final keepsSent = account.provider?.keepsSent ?? false;
    if (keepsSent && answered == null) return '';
    try {
      return await _quietly(account, (session) async {
        final folders = await session.folders();
        if (answered != null) {
          await openFolder(session, answered, toChange: true, folders: folders);
          await session.mark([answered.uid], r'\Answered', isSet: true);
        }
        if (keepsSent) return '';
        final sent = folderFor(folders, FolderRole.sent);
        if (sent == null) return ' There is no folder for a copy of it.';
        await session.select(sent);
        // Some services put it there themselves.
        if (!await session.hasMessage(draft.messageId)) {
          await session.append(sent, source);
        }
        return '';
      });
    } on Exception {
      return ' A copy could not be put into the folder of sent emails.';
    }
  }

  Future<bool> _isInSent(MailAccount account, String messageId) async {
    try {
      return await _quietly(account, (session) async {
        final sent = folderFor(await session.folders(), FolderRole.sent);
        if (sent == null) return false;
        await session.select(sent);
        return session.hasMessage(messageId);
      });
    } on Exception {
      return false;
    }
  }

  Future<T> _quietly<T>(
    MailAccount account,
    Future<T> Function(ImapSession session) body,
  ) async {
    final cancel = CancelToken();
    final timer = Timer(_afterwards, () => cancel.cancel('It takes too long.'));
    try {
      return await _kernel.mail.read(account, cancel, body);
    } finally {
      timer.cancel();
      cancel.dispose();
    }
  }
}
