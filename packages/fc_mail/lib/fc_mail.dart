/// E-mail: reading it with IMAP, sending it with SMTP, and what messages are
/// made of.
///
/// Nothing here knows about agents. Every connection is encrypted, and every
/// server has to prove who it is.
library;

export 'src/accounts/autoconfig.dart';
export 'src/accounts/known_providers.dart';
export 'src/accounts/mail_provider.dart';
export 'src/imap/imap_session.dart' show ImapSession, MailSource, OpenFolder;
export 'src/imap/mail_folder.dart' show FolderRole, MailFolder;
export 'src/imap/mail_head.dart' show MailHead;
export 'src/imap/mail_query.dart' show MailQuery;
export 'src/mail_failure.dart';
export 'src/message/charsets.dart' show decodeNamed;
export 'src/message/mail_address.dart';
export 'src/message/mail_draft.dart';
export 'src/message/mail_headers.dart' show MailHeaders;
export 'src/message/mail_message.dart'
    show MailAttachment, MailMessage, MailText;
export 'src/net/mail_network.dart';
export 'src/net/mail_server.dart';
export 'src/smtp/smtp_session.dart' show SmtpSession;
