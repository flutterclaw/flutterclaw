part of 'browser_tools.dart';

/// What reaches behind a page: scripts of the agent, cookies and storage. All of
/// it is done as the user, with what a site knows them by.
final class BrowserScriptTool extends BrowserTool {
  const BrowserScriptTool._(super._pages) : super._();

  static const List<String> _actions = [
    'run',
    'on_open',
    'read',
    'set',
    'delete',
  ];
  static const List<String> _places = ['cookies', 'storage', 'session'];

  /// The card shows the beginning and opens the rest, so this is what somebody
  /// can still look through.
  static const int _mostScript = 20000;

  @override
  Map<String, ToolRisk> get _risks => const {
    'run': ToolRisk.outbound,
    'on_open': ToolRisk.outbound,
    'read': ToolRisk.outbound,
    'set': ToolRisk.outbound,
    'delete': ToolRisk.outbound,
  };

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_script',
    'Runs JavaScript in the open page after the user has agreed, now or '
        'whenever a page of the site opens in this tab. Or reads, sets and '
        'deletes what the site keeps in the browser. For what the other '
        'browser tools cannot do.',
    schema(
      {
        'action': action(_actions),
        'site': string('Host of the open page, such as shop.com'),
        'script': string(
          'Body of an async function; return what you want to know',
        ),
        'where': choice(_places, 'For read, set and delete; default cookies'),
        'name': string('For read and delete: only this one'),
        'value': string('For set'),
        'domain': string('For cookies'),
        'path': string('For cookies; default /'),
        'days': integer('For cookies: how long; default until it is closed'),
        'secure': boolean('For cookies'),
        'http_only': boolean('For cookies: hidden from scripts'),
      },
      required: ['action', 'site'],
    ),
    risk: ToolRisk.outbound,
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final say = request.say;
    final action = args.choice('action', _actions);
    final site = plainHost(args.require('site', max: 300));
    if (action == 'run' || action == 'on_open') {
      return BrowserTool._atSite(
        request,
        action == 'run'
            ? say('Run a script on a web page')
            : say('Run a script on each page of a site that opens'),
        operation: action,
        site: site,
        explanation: action == 'run'
            ? say(
                'It can do there what you can do, as you, and the agent gets '
                'what it returns.',
              )
            : say(
                'It can do there what you can do, as you. It runs in this tab '
                'until the tab is closed.',
              ),
        body: _scriptIn(args),
        isWhole: true,
        always: (
          scope: 'script $site',
          label: say('running scripts on {site}', {'site': site}),
        ),
      );
    }
    final isCookie = _placeOf(args) == 'cookies';
    final name = args.text('name', max: 300);
    return BrowserTool._atSite(
      request,
      switch ((action, isCookie)) {
        ('read', true) => say('Read the cookies of a site'),
        ('read', false) => say('Read what a site keeps in the browser'),
        ('set', true) => say('Set a cookie of a site'),
        ('set', false) => say('Change what a site keeps in the browser'),
        (_, true) => say('Delete cookies of a site'),
        (_, false) => say('Delete what a site keeps in the browser'),
      },
      operation: action,
      site: site,
      explanation: switch (action) {
        'read' => say(
          'Sites recognize you by this. Whoever has it can use the site as you, '
          'and the agent gets to see it.',
        ),
        'set' => say(
          'Sites recognize you by this. Afterwards the site may take you for '
          'somebody else.',
        ),
        _ => say(
          'Sites recognize you by this. Afterwards you may be signed out there.',
        ),
      },
      lines: [
        name == null
            ? say('All of it')
            : say('Name: {name}', {'name': quoted(name)}),
        if (action == 'set') ..._valueLines(args, say, isCookie: isCookie),
      ],
      isWhole: true,
      always: action == 'read'
          ? (
              scope: 'read $site',
              label: say('reading what {site} keeps in the browser', {
                'site': site,
              }),
            )
          : (
              scope: 'change $site',
              label: say('changing what {site} keeps in the browser', {
                'site': site,
              }),
            ),
    );
  }

  static List<String?> _valueLines(
    Arguments args,
    Phrases say, {
    required bool isCookie,
  }) => [
    detail(say, _valueIn(args), (text) => say('Value: {text}', {'text': text})),
    if (isCookie) ...[
      if (args.text('domain', max: 300) case final domain?)
        say('For all pages below {site}', {'site': quoted(domain)}),
      if (args.integer('days', min: 1, max: 400) case final days?)
        say('Days until it ends: {count}', {'count': days}),
    ],
  ];

  static String _placeOf(Arguments args) =>
      args.choice('where', _places, 'cookies');

  static String _scriptIn(Arguments args) {
    final script = args.require('script', max: 100000);
    if (script.length > _mostScript) {
      throw const PhoneToolError(
        'The user could not look through this script: at most $_mostScript '
        'characters. Split it into several calls. What one leaves in window is '
        'there for the next.',
      );
    }
    return script;
  }

  static String _valueIn(Arguments args) {
    final value = args.text('value', max: 100000, mayBeEmpty: true);
    if (value == null) throw const PhoneToolError('"value" is missing.');
    if (value.length > _mostScript) {
      throw const PhoneToolError(
        'The user could not look through this value: at most $_mostScript '
        'characters.',
      );
    }
    return value;
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    final site = plainHost(args.require('site', max: 300));
    final page = _page(request);
    return _on(request, page, () async {
      await page.checkSite(site);
      switch (action) {
        case 'run':
          final text = await page.runScript(site, _scriptIn(args));
          final shown = text.isEmpty
              ? 'The script ran and returned nothing.'
              : 'The script returned:\n'
                    '${cut(withoutCardNumbers(text), PageOutline.maxChars)}';
          final window = page.takeWindow();
          return window == null
              ? shown
              : '$shown\n${await _beside(request, page, window)}';
        case 'on_open':
          await page.startWith(site, 'script', _scriptIn(args));
          return 'The script runs from now on whenever a page of $site opens in '
              'this tab, before its own scripts. For this page, open it again.';
        default:
          return _placeOf(args) == 'cookies'
              ? await _cookies(page, action, args, request.clock.now())
              : await _storage(page, action, args);
      }
    });
  }

  static Future<String> _storage(
    BrowserPage page,
    String action,
    Arguments args,
  ) async {
    final where = _placeOf(args);
    final name = args.text('name', max: 300);
    if (action == 'set') {
      await page.storage(
        where,
        name: args.require('name', max: 300),
        value: _valueIn(args),
      );
      return 'It is set.';
    }
    final answer = await page.storage(
      where,
      name: name,
      isRemoved: action == 'delete',
    );
    final count = answer.integer('count') ?? 0;
    if (action == 'delete') return '$count deleted.';
    return count == 0
        ? '(Nothing is kept there.)'
        : cut(answer.str('text') ?? '', PageOutline.maxChars)!;
  }

  static Future<String> _cookies(
    BrowserPage page,
    String action,
    Arguments args,
    DateTime now,
  ) async {
    final name = args.text('name', max: 300);
    if (action == 'set') {
      final host = page.address!.host;
      final domain = args
          .text('domain', max: 300)
          ?.toLowerCase()
          .replaceFirst(RegExp(r'^\.'), '');
      if (domain != null &&
          (!domain.contains('.') ||
              host != domain && !host.endsWith('.$domain'))) {
        throw PhoneToolError('"domain" has to be $host or end it.');
      }
      final days = args.integer('days', min: 1, max: 400);
      final cookie = WebCookie(
        name: args.require('name', max: 300),
        value: _valueIn(args),
        domain: domain,
        path: args.text('path', max: 500) ?? '/',
        expires: days == null ? null : now.toUtc().add(Duration(days: days)),
        isSecure: args.flag('secure') ?? page.address!.isScheme('https'),
        isHttpOnly: args.flag('http_only') ?? false,
      );
      if ('${cookie.name}${cookie.value}${cookie.path}'.contains(_noCookie)) {
        throw const PhoneToolError(
          'A cookie cannot hold line breaks or semicolons.',
        );
      }
      await page.setCookie(cookie);
      return 'It is set. The site gets it with the next request.';
    }
    final found = [
      for (final cookie in await page.cookies())
        if (name == null || cookie.name == name) cookie,
    ];
    if (action == 'delete') {
      for (final cookie in found) {
        await page.deleteCookie(cookie);
      }
      return '${found.length} deleted.';
    }
    return found.isEmpty
        ? '(There are none.)'
        : cut(found.map(_line).join('\n'), PageOutline.maxChars)!;
  }

  static final RegExp _noCookie = RegExp(r'[\x00-\x1f\x7f;]');

  static String _line(WebCookie it) => [
    '${it.name}=${it.value}',
    if (it.domain case final domain?) 'domain $domain',
    if (it.path != '/') 'path ${it.path}',
    if (it.expires case final expires?) 'until ${expires.toIso8601String()}',
    if (it.isHttpOnly) 'hidden from scripts',
  ].join('; ');
}
