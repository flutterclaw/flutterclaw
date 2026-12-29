part of 'browser_tools.dart';

final class BrowserActTool extends BrowserTool {
  const BrowserActTool._(super._pages) : super._();

  @override
  Map<String, ToolRisk> get _risks => const {
    'act': ToolRisk.outbound,
    'commit': ToolRisk.spend,
  };

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_act',
    'Fills in fields and taps buttons that send or change something, after '
        'the user has agreed to exactly these steps. Put a whole form and its '
        'button into one call. Never for passwords, codes or card numbers: '
        'those are for browser_ask_user.',
    schema(
      {
        'action': choice(
          ['act', 'commit'],
          'commit for anything about money or an account: pay, order, book, '
          'subscribe, register, delete the account',
        ),
        'site': string('Host of the page, such as shop.com'),
        'steps': array(
          schema(
            {
              'ref': string(),
              'name': string('Its name, as on the page'),
              'text': string('Put this in, or choose this option'),
              'enter': boolean('Press Enter afterwards'),
              'file': string('Path in the workspace, for a file field'),
            },
            required: ['ref', 'name'],
          ),
          'In order. Without text, enter or file: tap',
        ),
      },
      required: ['action', 'site', 'steps'],
    ),
    // The highest of its actions, as for an action nobody knows.
    risk: ToolRisk.spend,
    timeout: const Duration(minutes: 3),
  );

  /// The site and the names are the ones the call has to be right about: nothing
  /// is done when the page says otherwise.
  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', const ['act', 'commit']);
    final site = plainHost(args.require('site', max: 300));
    final steps = _stepsOf(args);
    final isCommit = action == 'commit';
    final say = request.say;
    return card(
      say,
      isCommit
          ? say('Order, pay or sign up on a web page')
          : say('Use a web page'),
      operation: action,
      explanation: isCommit
          ? say(
              'This can cost money or commit you to something. It does exactly these '
              'steps.',
            )
          : say('It does exactly these steps, and they can send something.'),
      site: site,
      lines: [
        for (final (index, step) in steps.indexed)
          '${index + 1}. ${step.inWords(say)}',
      ],
      canBeUndone: false,
      always: isCommit || site.isEmpty || _isMessenger(site)
          ? null
          : (
              scope: 'act $site',
              label: say('using pages of {site}', {'site': site}),
            ),
    );
  }

  /// The web pages of the messengers through which the owner talks to agents.
  /// An agent that may use them without being asked could send itself orders in
  /// the name of the owner, and press "Allow" below its own questions.
  static bool _isMessenger(String site) => const {
    'whatsapp.com',
    'wa.me',
    'telegram.org',
    'discord.com',
    'slack.com',
    'signal.org',
  }.any((name) => site == name || site.endsWith('.$name'));

  static List<BrowserStep> _stepsOf(Arguments args) =>
      readSteps(args.list('steps', max: 30) ?? const [], refOf: _refOf);

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final mayCommit =
        args.choice('action', const ['act', 'commit']) == 'commit';
    final site = args.require('site', max: 300);
    final steps = _stepsOf(args);
    final page = _page(request);
    return _on(request, page, () async {
      final done = await BrowserSteps(
        page,
        workspace: request.workspace,
        site: site,
        mayCommit: mayCommit,
        cancel: request.cancel,
      ).run(steps);
      return '$done\n${await page.changes()}';
    });
  }
}

final class BrowserAskUserTool extends BrowserTool {
  const BrowserAskUserTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_ask_user',
    'Shows the page to the user on the phone, who does what only they may do: '
        'sign in, type a password or a card number, solve a captcha. Returns '
        'the page after that. When they are not in the app they are told, and the '
        'call waits for them.',
    schema(
      {'reason': string('What they should do, in one sentence')},
      required: ['reason'],
    ),
    risk: ToolRisk.write,
    needsForeground: true,
    waitsForUser: true,
    timeout: const Duration(minutes: 15),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    return card(
      say,
      say('Show you a web page'),
      explanation: say(
        'The page opens on your screen. There you do what only you may do.',
      ),
      site: _host(request),
      lines: [
        detail(
          say,
          request.arguments.require('reason', max: 300),
          (text) => say('Reason: {text}', {'text': text}),
        ),
      ],
      always: (scope: 'show', label: say('showing you web pages')),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final reason = revealed(request.arguments.require('reason', max: 300));
    final page = _page(request);
    return _on(request, page, () async {
      final isDone = await page.letUserContinue(
        askedBy: request.askedBy,
        reason: reason,
        cancel: request.cancel,
      );
      if (!isDone) {
        throw const PhoneUnavailable(
          Obstacle.dismissed,
          'The user closed the page without finishing. Ask them what they '
          'want.',
        );
      }
      return page.outline();
    });
  }
}
