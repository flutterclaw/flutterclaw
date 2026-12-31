import 'package:fc_mail/fc_mail.dart';

import '../../api/mail.dart';
import '../text_window.dart';
import '../tool_failure.dart';

/// Why mail did not work, for the model.
ToolFailure mailFailure(MailFailure failure, MailAccount account) {
  final says = failure.says == null
      ? ''
      : ' The server says: "${oneLine(failure.says!, 200)}".';
  if (failure.isUnknown) {
    return ToolFailure(
      'The connection ended before the server confirmed it. Nobody knows '
      'whether it was done. Do not repeat it. Look at the folder, and tell the '
      'user.$says',
      wasExecuted: true,
    );
  }
  const settings = 'the app, under Connect, Email';
  final address = account.address;
  return ToolFailure(switch (failure.problem) {
    MailProblem.unreachable =>
      'The mail server of $address cannot be reached. Try it later.',
    MailProblem.noAnswer =>
      'The mail server of $address stopped answering. Nothing was changed. '
          'It can be tried once more.',
    MailProblem.certificate =>
      'The mail server of $address cannot prove who it is, so nothing was '
          'sent to it. Tell the user.',
    MailProblem.noEncryption =>
      'The mail server of $address offers no encryption, so nothing was sent '
          'to it. Tell the user.',
    MailProblem.signInRefused when !account.hasPassword =>
      'The password of $address is missing. The user has to enter it in '
          '$settings.',
    MailProblem.signInRefused when account.signsInWithGoogle =>
      'Google no longer lets the app into $address. The user has to sign in '
          'with Google again in $settings. Do not try it again.',
    MailProblem.signInRefused || MailProblem.passwordsRefused =>
      'The mail server does not accept the password of $address. The user '
          'has to look at it in $settings. Do not try it again.$says',
    MailProblem.appPasswordNeeded =>
      'The mail server of $address wants a password for apps instead of the '
          'usual one. The user has to enter one in $settings. Do not try it '
          'again.',
    MailProblem.accessOff =>
      'The mail service of $address does not let programs in until the user '
          'allows it in the settings of the service. Do not try it again.'
          '$says',
    MailProblem.tryLater =>
      'The mail server of $address is busy or had too many requests. Try it '
          'later.$says',
    MailProblem.notFound => 'It is not there.$says',
    MailProblem.tooLarge => 'It is too large for the mail server.$says',
    MailProblem.refused when failure.recipient != null =>
      'The mail server refused the address ${failure.recipient}, so the '
          'email was sent to nobody.$says',
    MailProblem.refused => 'The mail server refused it.$says',
    MailProblem.notUnderstood =>
      'The mail server of $address gave an answer that cannot be read.',
  }, wasExecuted: failure.problem != MailProblem.unreachable);
}

/// The names of folders by what they are for, which work for every account.
const Map<String, FolderRole> folderRoles = {
  'inbox': FolderRole.inbox,
  'sent': FolderRole.sent,
  'drafts': FolderRole.drafts,
  'archive': FolderRole.archive,
  'spam': FolderRole.junk,
  'trash': FolderRole.trash,
};

/// The folder called [name]: what it is for, or its own name.
MailFolder folderNamed(List<MailFolder> folders, String name) {
  final wanted = name.trim();
  final usable = folders.where((folder) => folder.holdsMail);
  final own =
      usable.where((folder) => folder.path == wanted).firstOrNull ??
      usable
          .where((folder) => folder.path.toLowerCase() == wanted.toLowerCase())
          .firstOrNull;
  final role = folderRoles[wanted.toLowerCase()];
  final found =
      own ??
      (role == null
          ? null
          : folderFor(folders, role) ??
                // Gmail has no folder for the archive but one with everything.
                (role == FolderRole.archive
                    ? folderFor(folders, FolderRole.all)
                    : null));
  if (found != null) return found;
  final names = [for (final folder in usable.take(50)) folder.path];
  throw ToolFailure(
    'There is no folder "$wanted". There are: ${names.join(', ')}.',
  );
}

MailFolder? folderFor(List<MailFolder> folders, FolderRole role) => folders
    .where((folder) => folder.role == role && folder.holdsMail)
    .firstOrNull;
