import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';

/// The servers of an account somebody enters by hand.
final class ServerFieldsController {
  final incoming = TextEditingController();
  final outgoing = TextEditingController();
  final user = TextEditingController();

  void dispose() {
    incoming.dispose();
    outgoing.dispose();
    user.dispose();
  }

  /// Fills in what most services call their servers, where nothing stands yet.
  void suggest(String address) {
    final domain = address.contains('@') ? address.split('@').last : '';
    if (domain.isEmpty) return;
    if (incoming.text.trim().isEmpty) incoming.text = 'imap.$domain';
    if (outgoing.text.trim().isEmpty) outgoing.text = 'smtp.$domain';
  }

  MailServer? get imap => _read(incoming.text, 993);
  MailServer? get smtp => _read(outgoing.text, 465);
  bool get isComplete => imap != null && smtp != null;
  String? get userOrNull => user.text.trim().isEmpty ? null : user.text.trim();

  /// "mail.example.com" or "mail.example.com:143". Null for anything else.
  static MailServer? _read(String text, int usualPort) {
    final match = RegExp(r'^([^\s:/]+)(?::(\d{1,5}))?$')
        .firstMatch(text.trim());
    if (match == null) return null;
    final host = match[1]!.toLowerCase();
    final port = match[2] == null ? usualPort : int.parse(match[2]!);
    return host.contains('.') && isMailHost(host) && port >= 1 && port <= 65535
        ? MailServer.at(host, port)
        : null;
  }
}

/// The rows of a section with [fields].
List<Widget> serverFields(
  Words words,
  ServerFieldsController fields, {
  required ValueChanged<String> onChanged,
}) {
  Widget server(String label, TextEditingController text, MailServer? read) =>
      FcFieldRow(
        label: label,
        controller: text,
        error: text.text.trim().isNotEmpty && read == null
            ? words.emailServerWrong
            : null,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        autocorrect: false,
        onChanged: onChanged,
      );
  return [
    server(words.emailIncoming, fields.incoming, fields.imap),
    server(words.emailOutgoing, fields.outgoing, fields.smtp),
    FcFieldRow(
      label: words.emailUser,
      controller: fields.user,
      hint: words.emailUserHint,
      textInputAction: TextInputAction.done,
      autocorrect: false,
      onChanged: onChanged,
    ),
  ];
}
