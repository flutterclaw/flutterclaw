import 'package:meta/meta.dart';

import 'imap_values.dart';
import 'mailbox_name.dart';

/// What a folder is for, whatever it is called.
enum FolderRole { inbox, sent, drafts, archive, junk, trash, all }

@immutable
final class MailFolder {
  const MailFolder({
    required this.path,
    required this.wireName,
    this.role,
    this.holdsMail = true,
  });

  /// The name people see, with the names of the folders it lies in.
  final String path;

  /// The name in commands.
  final String wireName;
  final FolderRole? role;

  /// False for one that only holds other folders.
  final bool holdsMail;

  @override
  String toString() => path;
}

/// Reads the answers to `LIST`. A role comes from the server where it says one
/// (RFC 6154), and otherwise from names mail programs have always used.
List<MailFolder> foldersOf(Iterable<List<Object?>> answers) {
  final read = [for (final answer in answers) ?_folderOf(answer)];
  final given = {for (final folder in read) ?folder.role};
  final folders = <MailFolder>[];
  for (final folder in read) {
    var role = folder.role;
    if (role == null && folder.holdsMail) {
      final guess = _usualNames[_lastName(folder.path)];
      if (guess != null && given.add(guess)) role = guess;
    }
    folders.add(
      MailFolder(
        path: folder.path,
        wireName: folder.wireName,
        role: role,
        holdsMail: folder.holdsMail,
      ),
    );
  }
  return folders;
}

MailFolder? _folderOf(List<Object?> answer) {
  if (answer.length < 3) return null;
  final wire = imapText(answer[2]);
  if (wire == null || wire.isEmpty) return null;
  final flags = {
    if (answer.first case final List<Object?> list)
      for (final flag in list) ?imapText(flag)?.toLowerCase(),
  };
  final isInbox = wire.toUpperCase() == 'INBOX';
  return MailFolder(
    path: isInbox ? 'INBOX' : decodeMailboxName(wire),
    wireName: wire,
    role: isInbox
        ? FolderRole.inbox
        : _roles.entries
              .where((entry) => flags.contains(entry.key))
              .firstOrNull
              ?.value,
    holdsMail:
        !flags.contains(r'\noselect') && !flags.contains(r'\nonexistent'),
  );
}

String _lastName(String path) =>
    path.split(RegExp('[/.]')).last.trim().toLowerCase();

const Map<String, FolderRole> _roles = {
  r'\sent': FolderRole.sent,
  r'\drafts': FolderRole.drafts,
  r'\archive': FolderRole.archive,
  r'\junk': FolderRole.junk,
  r'\spam': FolderRole.junk,
  r'\trash': FolderRole.trash,
  r'\all': FolderRole.all,
  r'\allmail': FolderRole.all,
};

/// The names servers without roles give these folders, in the languages of the
/// services this app knows.
const Map<String, FolderRole> _usualNames = {
  'sent': FolderRole.sent,
  'sent messages': FolderRole.sent,
  'sent items': FolderRole.sent,
  'sent mail': FolderRole.sent,
  'gesendet': FolderRole.sent,
  'gesendete objekte': FolderRole.sent,
  'gesendete elemente': FolderRole.sent,
  'envoyés': FolderRole.sent,
  'messages envoyés': FolderRole.sent,
  'éléments envoyés': FolderRole.sent,
  'enviados': FolderRole.sent,
  'elementos enviados': FolderRole.sent,
  'posta inviata': FolderRole.sent,
  'inviata': FolderRole.sent,
  'inviati': FolderRole.sent,
  'wysłane': FolderRole.sent,
  'elementy wysłane': FolderRole.sent,
  'odeslané': FolderRole.sent,
  'отправленные': FolderRole.sent,
  '已发送': FolderRole.sent,
  '送信済みメール': FolderRole.sent,
  '보낸메일함': FolderRole.sent,
  'drafts': FolderRole.drafts,
  'draft': FolderRole.drafts,
  'entwürfe': FolderRole.drafts,
  'brouillons': FolderRole.drafts,
  'borradores': FolderRole.drafts,
  'rascunhos': FolderRole.drafts,
  'bozze': FolderRole.drafts,
  'черновики': FolderRole.drafts,
  '草稿箱': FolderRole.drafts,
  'archive': FolderRole.archive,
  'archives': FolderRole.archive,
  'archiv': FolderRole.archive,
  'junk': FolderRole.junk,
  'spam': FolderRole.junk,
  'bulk mail': FolderRole.junk,
  'bulk': FolderRole.junk,
  'junk e-mail': FolderRole.junk,
  'spamverdacht': FolderRole.junk,
  'unerwünscht': FolderRole.junk,
  'спам': FolderRole.junk,
  '垃圾邮件': FolderRole.junk,
  'trash': FolderRole.trash,
  'deleted messages': FolderRole.trash,
  'deleted items': FolderRole.trash,
  'deleted': FolderRole.trash,
  'papierkorb': FolderRole.trash,
  'gelöscht': FolderRole.trash,
  'corbeille': FolderRole.trash,
  'papelera': FolderRole.trash,
  'lixeira': FolderRole.trash,
  'cestino': FolderRole.trash,
  'kosz': FolderRole.trash,
  'koš': FolderRole.trash,
  'корзина': FolderRole.trash,
  'удаленные': FolderRole.trash,
  '已删除': FolderRole.trash,
};
