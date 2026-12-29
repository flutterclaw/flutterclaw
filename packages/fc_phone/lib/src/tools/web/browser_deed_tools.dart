part of 'browser_tools.dart';

final class BrowserActTool extends BrowserTool {
  const BrowserActTool._(super._pages) : super._();

  static const List<String> _actions = ['act', 'sign_in', 'commit'];

  @override
  Map<String, ToolRisk> get _risks => const {
    'act': ToolRisk.outbound,
    'sign_in': ToolRisk.outbound,
    'commit': ToolRisk.spend,
  };

  @override
  Map<String, HostRecipient> get _recipients => const {
    'act': HostRecipient.site('site', never: messengerSites),
    'sign_in': HostRecipient.site('site', never: messengerSites),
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
          _actions,
          'sign_in to sign in with an account the user has. commit for '
          'anything about money or what becomes of an account: pay, order, '
          'book, subscribe, register, change the password, delete the account',
        ),
        'site': string('Host of the page, such as shop.com'),
        'steps': array(
          schema({
            'ref': string(),
            'name': string('Its name, as on the page'),
            'text': string('Put this in, or choose this option'),
            'enter': boolean('Press Enter afterwards'),
            'key': string(
              'Only press this, such as Delete or Ctrl+A. Without ref and '
              'name for the whole page',
            ),
            'file': string('Path in the workspace, for a file field'),
          }),
          'In order. Without text, enter, file or key: tap',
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
    final action = args.choice('action', _actions);
    final site = plainHost(args.require('site', max: 300));
    final steps = _stepsOf(args);
    final say = request.say;
    final lines = [
      for (final (index, step) in steps.indexed)
        '${index + 1}. ${step.inWords(say)}',
    ];
    if (action == 'commit') {
      return card(
        say,
        say('Order, pay or sign up on a web page'),
        operation: action,
        explanation: say(
          'This can cost money or commit you to something. It does exactly these '
          'steps.',
        ),
        site: site,
        lines: [
          ...lines,
          for (final words in await _besideLast(request, site, steps))
            say('On the page: {words}', {'words': quoted(words, max: 240)}),
        ],
        canBeUndone: false,
      );
    }
    final isSignIn = action == 'sign_in';
    return BrowserTool._atSite(
      request,
      isSignIn ? say('Sign in on a web page') : say('Use a web page'),
      operation: action,
      site: site,
      explanation: isSignIn
          ? say(
              'It signs in as you and does exactly these steps. Passwords and '
              'codes are left for you to type.',
            )
          : say('It does exactly these steps, and they can send something.'),
      lines: lines,
      always: isSignIn
          ? (
              scope: 'sign in $site',
              label: say('signing in at {site}', {'site': site}),
            )
          : (
              scope: 'act $site',
              label: say('using pages of {site}', {'site': site}),
            ),
    );
  }

  /// What the page says next to the last thing that is pressed, such as the
  /// total. Nothing when it cannot be read: the steps are there anyway, and
  /// [run] refuses them on another page.
  Future<List<String>> _besideLast(
    ToolRequest request,
    String site,
    List<BrowserStep> steps,
  ) async {
    final ref = steps.lastWhereOrNull((step) => step.ref.isNotEmpty)?.ref;
    if (ref == null) return const [];
    try {
      final page = _page(request);
      return await request.cancel
          .race(
            page.alone(
              () async => plainHost(page.host) == site
                  ? await page.wordsBeside(ref)
                  : const <String>[],
            ),
          )
          .timeout(const Duration(seconds: 2));
    } on Exception catch (error) {
      if (error is CancelledException) rethrow;
      return const [];
    }
  }

  static List<BrowserStep> _stepsOf(Arguments args) =>
      readSteps(args.list('steps', max: 30) ?? const [], refOf: _refOf);

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final most = switch (args.choice('action', _actions)) {
      'act' => Deed.act,
      'sign_in' => Deed.signIn,
      _ => Deed.commit,
    };
    final site = args.require('site', max: 300);
    final steps = _stepsOf(args);
    final page = _page(request);
    return _on(request, page, () async {
      final done = await BrowserSteps(
        page,
        workspace: request.workspace,
        site: site,
        most: most,
        cancel: request.cancel,
      ).run(steps);
      return '$done\n${await _outcome(request, page)}';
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
