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
import '../web/download.dart';
import 'known_mails.dart';
import 'mail_ids.dart';
import 'mail_text.dart';
import 'mail_words.dart';

/// The calls of `email` that only look.
final class MailReader {
  MailReader(this._kernel, this._known);

  static const int pageSize = 20;
  static const int maxRead = 10;

  /// Enough for the text of every ordinary message, without its files.
  static const int _maxTextBytes = 1024 * 1024;

  /// More than any service takes in one message.
  static const int _maxBytes = 50 * 1024 * 1024;
  static const int _maxMeteredBytes = 12 * 1024 * 1024;
  static const int _maxFiles = 30;

  /// Where attachments go in the workspace.
  static const String folder = 'email';

  final Kernel _kernel;
  final KnownMails _known;

  String? get _zone => _kernel.host.status.timeZone;

  Future<ToolResult> folders(ImapSession session, ToolContext context) async {
    final folders = await session.folders();
    final names = {
      for (final MapEntry(:key, :value) in folderRoles.entries) value: key,
    };
    return ToolResult(
      text: [
        'Folders:',
        for (final folder in folders.take(300))
          if (folder.holdsMail)
            '- ${oneLine(folder.path, 200)}'
                '${names[folder.role] == null ? '' : ' (${names[folder.role]})'}',
      ].join('\n'),
      summary: context.say('Looked at the folders'),
    );
  }

  Future<ToolResult> search(
    ImapSession session,
    MailAccount account,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final folder = folderNamed(
      await session.folders(),
      arguments.text('folder') ?? 'inbox',
    );
    final open = await session.select(folder);
    final query = queryOf(arguments);
    final skip = (max(arguments.integer('page') ?? 1, 1) - 1) * pageSize;
    final List<MailHead> heads;
    final int count;
    if (query.isEverything) {
      count = open.count;
      heads = await session.newest(pageSize, skip: skip);
    } else {
      final found = await session.search(query);
      count = found.length;
      heads = await session.heads(found.skip(skip).take(pageSize).toList());
    }
    final lines = [
      for (final head in heads)
        mailLine(head, _idOf(head, account, open), _zone),
    ];
    return ToolResult(
      text: [
        if (count == 0)
          'No emails in ${folder.path} fit.'
        else
          '$count in ${folder.path}, newest first, page ${skip ~/ pageSize + 1} '
              'of ${(count / pageSize).ceil()}:',
        ...lines,
      ].join('\n'),
      summary: context.say('Found: {count}', {'count': count}),
    );
  }

  static MailQuery queryOf(JsonMap arguments) {
    final since = arguments.text('since');
    final day = since == null ? null : DateTime.tryParse(since.trim());
    if (since != null && day == null) {
      throw ToolFailure('"$since" is not a day. Write it as 2027-01-31.');
    }
    return MailQuery(
      from: arguments.text('from'),
      to: arguments.strings('to').firstOrNull,
      text: arguments.text('text'),
      since: day,
      onlyUnread: arguments.flag('unread'),
    );
  }

  MailId _idOf(MailHead head, MailAccount account, OpenFolder open) {
    final id = MailId(
      account: account.id,
      folder: open.folder.path,
      validity: open.validity,
      uid: head.uid,
    );
    _known.add(id, head);
    return id;
  }

  Future<ToolResult> read(
    ImapSession session,
    List<MailId> ids,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final folder = await openFolder(session, ids.first);
    final savesFiles = arguments.flag('save_attachments');
    final parts = <String>[];
    final saved = <String>[];
    String? subject;
    for (final id in ids) {
      final mail = await _fetch(session, id, savesFiles: savesFiles);
      if (mail == null) {
        parts.add('$id is not there any more.');
        continue;
      }
      _known.add(id, mail.head);
      final (:message, :text) = await readMail(mail.bytes, context.cancel);
      subject ??= oneLine(message.headers.subject, 200);
      final names = savesFiles
          ? _save(message.attachments, context)
          : const <String>[];
      saved.addAll(names);
      parts.add(
        _shown(
          id,
          mail,
          message,
          text,
          savedAs: names,
          isCut: mail.head.size > mail.bytes.length,
        ),
      );
    }
    return ToolResult(
      text: parts.join('\n\n----------\n\n'),
      summary: ids.length == 1 && (subject?.isNotEmpty ?? false)
          ? context.say('Read: {name}', {'name': subject!})
          : context.say('Read: {count}', {'count': ids.length}),
      data: {
        if (saved.isNotEmpty) 'paths': saved,
        'folder': folder.folder.path,
      },
    );
  }

  Future<MailSource?> _fetch(
    ImapSession session,
    MailId id, {
    required bool savesFiles,
  }) async {
    if (!savesFiles) return session.fetch(id.uid, maxBytes: _maxTextBytes);
    final limit = _kernel.host.status.isMetered ? _maxMeteredBytes : _maxBytes;
    final head = (await session.heads([id.uid])).firstOrNull;
    if (head == null) return null;
    if (head.size > limit) {
      throw ToolFailure(
        'The email with its files is larger than ${formatBytes(limit)}'
        '${_kernel.host.status.isMetered ? ', the most over mobile data' : ''}. '
        'Read it without save_attachments.',
        wasExecuted: true,
      );
    }
    return session.fetch(id.uid, maxBytes: limit);
  }

  String _shown(
    MailId id,
    MailSource mail,
    MailMessage message,
    String text, {
    required List<String> savedAs,
    required bool isCut,
  }) {
    final headers = message.headers;
    final replyTo = peopleIn(headers, 'reply-to');
    return [
      'id: $id',
      'From: ${peopleIn(headers, 'from')}',
      if (replyTo.isNotEmpty && replyTo != peopleIn(headers, 'from'))
        'Reply-To: $replyTo',
      'To: ${peopleIn(headers, 'to')}',
      if (headers['cc'] != null) 'Cc: ${peopleIn(headers, 'cc')}',
      if (headers.date case final date?) 'Date: ${mailTime(date, _zone)}',
      'Subject: ${oneLine(headers.subject, 500)}',
      for (final file in message.attachments)
        'File: ${file.name.isEmpty ? file.mimeType : oneLine(file.name, 200)}'
            '${isCut ? '' : ' (${formatBytes(file.bytes.length)})'}',
      if (isCut)
        'It is ${formatBytes(mail.head.size)} large. Only the beginning was '
            'loaded, so there may be more files.',
      if (savedAs.isNotEmpty) 'Saved in the workspace: ${savedAs.join(', ')}',
      '',
      if (text.isNotEmpty)
        text
      else if (message.isEncrypted)
        '(Encrypted for a mail program that has the key. Nobody else can read '
            'it.)'
      else
        '(No text)',
    ].join('\n');
  }

  static List<String> _save(
    List<MailAttachment> attachments,
    ToolContext context,
  ) {
    final files = WorkspaceFiles(context);
    final paths = <String>[];
    for (final file in attachments.take(_maxFiles)) {
      if (file.bytes.isEmpty) continue;
      final head = Uint8List.sublistView(
        file.bytes,
        0,
        min(file.bytes.length, 512),
      );
      final name = safeFileName(file.name);
      final mimeType = sniffMimeType(head, declared: file.mimeType, name: name);
      final resolved = freePlaceIn(folder, files, withEnding(name, mimeType));
      files.write(resolved, file.bytes);
      paths.add(files.relative(resolved));
    }
    return paths;
  }
}

/// Opens the folder of [id], and makes sure that it still is the one the id was
/// made for.
Future<OpenFolder> openFolder(
  ImapSession session,
  MailId id, {
  bool toChange = false,
  List<MailFolder>? folders,
}) async {
  final folder = folderNamed(folders ?? await session.folders(), id.folder);
  final open = await session.select(folder, toChange: toChange);
  if (open.validity != id.validity) {
    throw const ToolFailure(
      'The mail server has numbered this folder anew, so the ids are old. '
      'Search again.',
      wasExecuted: true,
    );
  }
  return open;
}
