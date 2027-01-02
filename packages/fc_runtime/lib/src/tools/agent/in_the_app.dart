import '../../api/tool.dart';
import '../../kernel/kernel.dart';

/// What the app does itself, so that it needs no service: nobody has to give
/// their mail to another company for what is there already.
///
/// The names of pages are those of the skill `flutterclaw`.
enum InTheApp {
  mail(
    {
      'mail', 'mails', 'email', 'emails', 'gmail', 'googlemail', 'outlook', //
      'hotmail', 'yahoo', 'gmx', 'imap', 'smtp',
    },
    tool: 'email',
    isThere: 'The app reads and sends email itself: use the tool email.',
    isMissing:
        'Email needs no service: the app reads and sends it itself, also with '
        'Gmail, Outlook, iCloud and Yahoo. The user adds the account under '
        '**Connect** > **Email** > **Add an email account**.',
  ),
  calendar(
    {'calendar', 'calendars', 'gcal', 'ical'},
    tool: 'calendar',
    isThere:
        'The app uses the calendar of the phone itself, with every account '
        'that the phone shows there: use the tool calendar.',
    isMissing:
        'The calendar needs no service: the app uses the one of the phone, '
        'with every account that the phone shows there. The user allows it '
        'under **Connect** > **What agents can use**.',
  ),
  contacts(
    {'contact', 'contacts', 'phonebook'},
    tool: 'contacts',
    isThere:
        'The app uses the contacts of the phone itself: use the tool contacts.',
    isMissing:
        'Contacts need no service: the app uses those of the phone. The user '
        'allows it under **Connect** > **What agents can use**.',
  ),
  messengers(
    {'whatsapp', 'telegram', 'signal', 'discord', 'slack'},
    tool: 'send_message',
    isThere:
        '$_messengers The tool send_message writes to those that are '
        'connected.',
    isMissing: _messengers,
  );

  const InTheApp(
    this.words, {
    required this.tool,
    required this.isThere,
    required this.isMissing,
  });

  static const String _messengers =
      'WhatsApp, Telegram, Signal, Discord and Slack are messengers of the app '
      'and need no service. The user connects one under **Connect** > '
      '**Messengers**.';

  /// Any of them means it, as a whole word: Mailchimp is no email account.
  final Set<String> words;

  /// The tool that does it, which is only there once the user has set it up.
  final String tool;
  final String isThere;
  final String isMissing;

  /// What to say to somebody who looks for a service with [wanted]. Empty when
  /// the app does nothing of that.
  static List<String> answersTo(
    String wanted,
    ToolContext context,
    Kernel kernel,
  ) {
    final given = wordsIn(wanted).toSet();
    final meant = [
      for (final each in values)
        if (each.words.any(given.contains)) each,
    ];
    if (meant.isEmpty) return const [];
    final tools = {
      for (final view in kernel.tools.toolsOf(
        context.agentId,
        by: context.principal,
      ))
        if (view.isAvailable) view.descriptor.name: view.isEnabled,
    };
    return [
      for (final each in meant)
        switch (tools[each.tool]) {
          true => each.isThere,
          false =>
            'The app does this itself with the tool ${each.tool}, but you may '
                'not use it here. $whatItMayUse',
          null => each.isMissing,
        },
    ];
  }

  static const String whatItMayUse =
      'What you may use stands under **Agents**, the agent, **Advanced** > '
      '**What it can use**.';
}

/// The words of [text] in lowercase.
List<String> wordsIn(String text) => [
  for (final word in text.toLowerCase().split(
    RegExp(r'[^\p{L}\p{N}]+', unicode: true),
  ))
    if (word.isNotEmpty) word,
];
