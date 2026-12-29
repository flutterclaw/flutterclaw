import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../api/tool.dart';
import '../tool_failure.dart';
import 'mail_ids.dart';
import 'mail_reader.dart' show openFolder;
import 'mail_words.dart';

/// What `mark` can say about an email, with its flag on the server.
const Map<String, ({String flag, bool isSet})> mailMarks = {
  'read': (flag: r'\Seen', isSet: true),
  'unread': (flag: r'\Seen', isSet: false),
  'flagged': (flag: r'\Flagged', isSet: true),
  'unflagged': (flag: r'\Flagged', isSet: false),
};

/// The calls of `email` that change where a message is or how it is marked.
final class MailSorter {
  const MailSorter();

  static const int maxAtOnce = 100;

  Future<ToolResult> mark(
    ImapSession session,
    List<MailId> ids,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final mark = mailMarks[arguments.str('as')];
    if (mark == null) {
      throw ToolFailure('Say in "as" which: ${mailMarks.keys.join(', ')}.');
    }
    await openFolder(session, ids.first, toChange: true);
    final there = await _there(session, ids);
    await session.mark(there, mark.flag, isSet: mark.isSet);
    return ToolResult(
      text:
          'Marked as ${arguments.str('as')}: ${there.length}.'
          '${_missing(ids, there)}',
      summary: context.say('Marked: {count}', {'count': there.length}),
    );
  }

  /// Moves messages to the folder [target].
  Future<ToolResult> move(
    ImapSession session,
    List<MailId> ids,
    String target,
    ToolContext context,
  ) async {
    final folders = await session.folders();
    final to = folderNamed(folders, target);
    final from = await openFolder(
      session,
      ids.first,
      toChange: true,
      folders: folders,
    );
    if (from.folder.wireName == to.wireName) {
      throw ToolFailure(
        to.role == FolderRole.trash
            ? 'They are in the trash already. Its owner or the mail service '
                  'empties it.'
            : 'They are in ${to.path} already.',
        wasExecuted: true,
      );
    }
    final there = await _there(session, ids);
    await session.move(there, to);
    return ToolResult(
      text:
          'Moved to ${to.path}: ${there.length}. Their ids are new there: '
          'search in that folder to go on with them.${_missing(ids, there)}',
      summary: context.say('Moved: {count}', {'count': there.length}),
    );
  }

  /// Servers say nothing about messages that are gone, so they are looked for
  /// first.
  static Future<List<int>> _there(ImapSession session, List<MailId> ids) async {
    final heads = await session.heads([for (final id in ids) id.uid]);
    if (heads.isEmpty) {
      throw const ToolFailure(
        'These emails are not there any more. Search again.',
        wasExecuted: true,
      );
    }
    return [for (final head in heads) head.uid];
  }

  static String _missing(List<MailId> ids, List<int> there) {
    final missing = ids.length - there.length;
    return missing == 0 ? '' : ' Not there any more: $missing.';
  }
}
