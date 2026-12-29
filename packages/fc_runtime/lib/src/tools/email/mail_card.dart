import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../api/tool.dart';
import '../text_window.dart';
import 'known_mails.dart';
import 'mail_sender.dart';
import 'written_letter.dart';

/// What the owner reads before an agent uses their mail.
final class MailCard {
  const MailCard(
    this._arguments,
    this._say, {
    required this.address,
    required this.accountId,
  });

  final JsonMap _arguments;
  final Phrases _say;

  /// The account.
  final String address;
  final String? accountId;

  String get _action => _arguments.str('action') ?? '';

  String? _scope(String kind) => accountId == null ? null : '$kind $accountId';

  ToolActionSummary looking() {
    String line(String text, String? value) =>
        value == null || value.isEmpty ? '' : _say(text, {'name': value});
    final ids = _arguments.strings('ids');
    final lines = [
      _say('Account: {name}', {'name': address}),
      if (_action == 'search') ...[
        _say('Folder: {name}', {
          'name': oneLine(_arguments.text('folder') ?? 'inbox', 200),
        }),
        line('From: {name}', oneLine(_arguments.str('from') ?? '', 200)),
        line(
          'To: {name}',
          oneLine(_arguments.strings('to').firstOrNull ?? '', 200),
        ),
        line(
          'With the words: {name}',
          oneLine(_arguments.str('text') ?? '', 500),
        ),
      ],
      if (_action == 'read') _say('Emails: {count}', {'count': ids.length}),
      if (_action == 'read' && _arguments.flag('save_attachments'))
        _say('Saves the files that came with it into the workspace.'),
    ];
    return ToolActionSummary(
      action: lines.where((line) => line.isNotEmpty).join('\n'),
      explanation: _say('Reads your email.'),
      scope: _scope('read'),
      scopeLabel: _say('reading the email of {address}', {'address': address}),
      facts: ActionFacts(operation: _action, canBeUndone: true),
    );
  }

  /// With all of it: who gets it, what is attached, and every word. HTML is
  /// shown as the text that its reader sees.
  ToolActionSummary sending() {
    final (:to, :cc, :bcc) = peopleOf(_arguments);
    final all = [...to, ...cc, ...bcc];
    final files = _arguments.strings('attachments');
    final letter = WrittenLetter.of(_arguments);
    final body = letter.text;
    final subject = _arguments.str('subject') ?? '';
    final addresses = {for (final one in all) one.key}.toList()..sort();
    final names = oneLine(addresses.join(', '), 300);
    String people(List<MailAddress> people) =>
        oneLine(people.map((one) => '$one').join(', '), 4000);
    // The files come first, because the text can have any lines.
    String content(String body) => [
      _say('Subject: {name}', {'name': oneLine(subject, 1000)}),
      if (files.isNotEmpty)
        _say('Files: {names}', {'names': oneLine(files.join(', '), 1000)}),
      if (letter.html != null) _say('With formatting (HTML)'),
      if (letter.addresses.isNotEmpty)
        _say('Pictures and links: {names}', {
          'names': oneLine(letter.addresses.join(', '), 4000),
        }),
      '',
      body,
    ].join('\n');
    return ToolActionSummary(
      action: [
        _say('From: {name}', {'name': address}),
        _say('To: {name}', {'name': people(to)}),
        if (cc.isNotEmpty) _say('Copy to: {name}', {'name': people(cc)}),
        if (bcc.isNotEmpty)
          _say('Hidden copy to: {name}', {'name': people(bcc)}),
        content(middleCut(body, 6000, say: _say)),
      ].join('\n'),
      explanation: _say('Sends an email.'),
      scope: addresses.isEmpty ? null : _scope('send ${addresses.join(',')}'),
      scopeLabel: _say('sending email to {name}', {'name': names}),
      facts: ActionFacts(
        operation: 'send',
        content: content(body),
        recipients: [for (final one in all) oneLine('$one', 200)],
        canBeUndone: false,
      ),
    );
  }

  ToolActionSummary sorting(List<MailTitle?> titles) {
    const shown = 15;
    final folder = oneLine(_arguments.str('folder') ?? '', 200);
    return ToolActionSummary(
      action: [
        switch (_action) {
          'trash' => _say('Move to the trash: {count}', {
            'count': titles.length,
          }),
          'move' => _say('Move to {name}: {count}', {
            'name': folder,
            'count': titles.length,
          }),
          _ => switch (_arguments.str('as')) {
            'read' => _say('Mark as read: {count}', {'count': titles.length}),
            'unread' => _say('Mark as unread: {count}', {
              'count': titles.length,
            }),
            'flagged' => _say('Flag: {count}', {'count': titles.length}),
            _ => _say('Remove the flag: {count}', {'count': titles.length}),
          },
        },
        for (final title in titles.take(shown))
          title == null
              ? '- ${_say('An email that is not known')}'
              : '- ${title.from}: ${title.subject}',
        if (titles.length > shown)
          _say('And {count} more', {'count': titles.length - shown}),
        _say('Account: {name}', {'name': address}),
      ].join('\n'),
      explanation: _say(
        'Changes where emails are or how they are marked. Nothing is deleted '
        'for good. If you allow it for longer, that also counts right after the '
        'agent has read what others wrote to you.',
      ),
      scope: _scope('sort'),
      scopeLabel: _say('sorting the email of {address}', {'address': address}),
      facts: ActionFacts(operation: _action, canBeUndone: true),
    );
  }
}
