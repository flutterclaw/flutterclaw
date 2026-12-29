part of 'browser_tools.dart';

final class BrowserWaitTool extends BrowserTool {
  const BrowserWaitTool._(super._pages) : super._();

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_wait',
    'Waits until words or the name of a button or field are on the open page, '
        'or until they or an element are gone. Returns what changed.',
    schema({
      'text': string('Words as on the page'),
      'ref': string('Instead: an element, for gone'),
      'gone': boolean('Wait until it is not there any more'),
      'seconds': integer('At most this long, up to 60; default 10'),
    }),
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final text = request.arguments.text('text', max: 300);
    return _looking(
      request,
      request.say('Wait for a web page'),
      lines: [if (text != null) quoted(text, max: 300)],
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final text = args.text('text', max: 300);
    final ref = args.text('ref', max: 40);
    final isGone = args.flag('gone') ?? false;
    final seconds = args.integer('seconds', min: 1, max: 60) ?? 10;
    if (text == null && (ref == null || !isGone)) {
      throw const PhoneToolError('Give "text", or "ref" with gone true.');
    }
    final page = _page(request);
    return _on(request, page, () async {
      final came = await page.waitFor(
        text: text,
        ref: ref == null ? null : _refOf(ref),
        isGone: isGone,
        seconds: seconds,
        cancel: request.cancel,
      );
      final what = came
          ? isGone
                ? 'It is gone.'
                : 'It is there.'
          : 'It did not happen within $seconds seconds.';
      return '$what\n${await _outcome(request, page)}';
    });
  }
}

/// The tabs of the conversation, and how their pages look to the site and to
/// the agent.
final class BrowserTabsTool extends BrowserTool {
  const BrowserTabsTool._(super._pages) : super._();

  static const List<String> _actions = [
    'list',
    'switch',
    'close',
    'view',
    'place',
  ];

  @override
  Map<String, ToolRisk> get _risks => const {
    'list': ToolRisk.read,
    'switch': ToolRisk.read,
    'close': ToolRisk.read,
    'view': ToolRisk.read,
    'place': ToolRisk.outbound,
  };

  @override
  String get _textArgument => 'user_agent';

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_tabs',
    'The open tabs: list, switch to and close them. view changes how the '
        'current one works and loads it again: for a computer instead of a '
        'phone, as another browser, in another size, without pictures. place '
        'answers a site that asks where the user is.',
    schema(
      {
        'action': action(_actions),
        'tab': integer('Number of the tab, for switch and close'),
        'as': choice(['phone', 'desktop'], 'For view'),
        'browser': choice([
          for (final it in PageBrowser.values) it.name,
        ], 'For view: say that it is this one'),
        'user_agent': string('For view: say exactly this instead'),
        'width': integer('For view'),
        'height': integer('For view'),
        'block': array(
          choice([for (final it in PageLoads.values) it.name]),
          'For view: what is not loaded; empty for nothing',
        ),
        'site': string('For place: host of the open page'),
        'latitude': number('For place'),
        'longitude': number('For place'),
        'accuracy': number('For place, in meters'),
      },
      required: ['action'],
    ),
    risk: ToolRisk.outbound,
  );

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    final args = request.arguments;
    switch (args.choice('action', _actions)) {
      case 'place':
        final (:site, :place) = _placeIn(args);
        return BrowserTool._atSite(
          request,
          say('Tell a web page where you are'),
          operation: 'place',
          site: site,
          explanation: say(
            'In this tab the site is told this place when it asks where you '
            'are. It does not have to be where you really are.',
          ),
          lines: [
            say('Place: {place}', {
              'place': '${place.latitude}, ${place.longitude}',
            }),
          ],
          always: (
            scope: 'place $site',
            label: say('telling {site} a place', {'site': site}),
          ),
        );
      case 'view':
        final agent = args.text('user_agent', max: 400);
        return _looking(
          request,
          say('Change how web pages are shown to the agent'),
          lines: [
            if (agent != null)
              say('It says that it is {name}', {'name': quoted(agent)}),
          ],
        );
      default:
        return _looking(request, say('Look at the open tabs'));
    }
  }

  static ({String site, PagePlace place}) _placeIn(Arguments args) {
    double within(String name, double most) => switch (args.number(name)) {
      final value? when value.abs() <= most => value,
      _ => throw PhoneToolError('"$name" is missing or out of range.'),
    };
    return (
      site: plainHost(args.require('site', max: 300)),
      place: PagePlace(
        latitude: within('latitude', 90),
        longitude: within('longitude', 180),
        accuracy: args.number('accuracy') == null
            ? 50
            : within('accuracy', 100000).abs(),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final conversation = BrowserTool._conversation(request);
    final tabs = _pages.tabsOf(conversation);
    PageTab wanted() {
      final number = args.integer('tab', min: 1, max: 1 << 30);
      return number == null
          ? throw const PhoneToolError('"tab" is missing.')
          : tabs.numbered(number) ??
                (throw PhoneToolError('There is no tab $number.'));
    }

    switch (args.choice('action', _actions)) {
      case 'list':
        return ToolResult(text: _listOf(tabs));
      case 'switch':
        final page = (tabs.current = wanted()).page;
        return _on(request, page, page.outline);
      case 'close':
        final isLast = tabs.all.length == 1;
        await request.wait(_pages.closeTab(conversation, wanted()));
        return ToolResult(text: isLast ? 'No tab is open.' : _listOf(tabs));
      case 'view':
        final page = _page(request);
        return _on(request, page, () async {
          final (:dress, :site) = _dressIn(args, page);
          final address = page.address;
          await page.dress(dress, site: site);
          if (address != null) await page.go(address, request.cancel);
          return page.outline();
        });
      default:
        final (:site, :place) = _placeIn(args);
        final page = _page(request);
        return _on(request, page, () async {
          await page.checkSite(site);
          await page.startWith(site, 'place', place.script);
          await page.runScript(site, place.script);
          return 'When ${page.host} asks for the place in this tab, it gets '
              '${place.latitude}, ${place.longitude}.\n'
              '${await page.changes()}';
        });
    }
  }

  static String _listOf(PageTabs tabs) => [
    for (final tab in tabs.all)
      'Tab ${tab.number}${tab == tabs.current ? ' (current)' : ''}: '
          '${tab.page.named}',
  ].join('\n');

  /// What is not said stays as it is.
  static ({PageDress dress, String? site}) _dressIn(
    Arguments args,
    BrowserPage page,
  ) {
    final before = page.worn;
    final normal = page.normalAgent;
    final kind = args.text('as') == null
        ? null
        : args.choice('as', const ['phone', 'desktop']);
    final browser = args.text('browser') == null
        ? null
        : PageBrowser.values.byName(
            args.choice('browser', [
              for (final it in PageBrowser.values) it.name,
            ]),
          );
    final isDesktop = kind == null ? before.width >= 1000 : kind == 'desktop';
    final isMade = kind != null || browser != null;
    final written = args.text('user_agent', max: 400);
    if (written != null && !RegExp(r'^[\x20-\x7e]+$').hasMatch(written)) {
      throw const PhoneToolError('"user_agent" has to be one line of ASCII.');
    }
    final size = switch (kind) {
      'desktop' => (width: 1280, height: 900),
      'phone' => (
        width: const PageDress().width,
        height: const PageDress().height,
      ),
      _ => (width: before.width, height: before.height),
    };
    final blocked = args.texts('block', max: 5, maxLength: 20);
    return (
      dress: PageDress(
        userAgent:
            written ??
            (!isMade
                ? before.userAgent
                : browser == null && !isDesktop
                ? null
                : agentOf(
                    browser ?? browserOf(normal),
                    isDesktop: isDesktop,
                    normal: normal,
                  )),
        width: args.integer('width', min: 200, max: 2560) ?? size.width,
        height: args.integer('height', min: 200, max: 4000) ?? size.height,
        blocked: blocked == null
            ? before.blocked
            : {
                for (final name in blocked)
                  PageLoads.values.asNameMap()[name] ??
                      (throw PhoneToolError(
                        '"${oneLineOf(name, 20)}" cannot be blocked.',
                      )),
              },
      ),
      site: written == null ? null : page.address?.host ?? '',
    );
  }
}
