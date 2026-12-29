part of 'browser_tools.dart';

/// Where the user is signed in, under names: for a second account on a site,
/// and for sites that forget the user with the app.
///
/// The model names them and never sees what is in them, so nothing here says
/// more than the hosts.
final class BrowserSignInsTool extends BrowserTool {
  const BrowserSignInsTool._(super._pages) : super._();

  static const List<String> _actions = ['list', 'save', 'load', 'delete'];

  @override
  Map<String, ToolRisk> get _risks => const {
    'list': ToolRisk.read,
    'save': ToolRisk.write,
    'load': ToolRisk.write,
    'delete': ToolRisk.write,
  };

  @override
  ToolDescriptor get _descriptor => BrowserTool._describe(
    'browser_sign_ins',
    'Keeps where the user is signed in under a name, and brings it back. save '
        'when they have signed in and the site forgets it, or before they use '
        'a second account there; it takes the sites opened in this chat, so do '
        'it while the page is open, and keeps other sites the name has already. '
        'load puts it in place of the current '
        'sign-in; open the page again after that.',
    schema(
      {
        'action': action(_actions),
        'name': string('Such as work: letters, digits, - and _'),
      },
      required: ['action'],
    ),
    risk: ToolRisk.write,
  );

  static String _nameIn(Arguments args) {
    final name = args.require('name', max: 100);
    return SignInShelf.isName(name)
        ? name
        : throw const PhoneToolError(
            '"name" can have letters, digits, - and _, at most 50.',
          );
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    final args = request.arguments;
    final action = args.choice('action', _actions);
    if (action == 'list') {
      return _looking(request, say('Look at the saved sign-ins'));
    }
    final (deed, explanation) = switch (action) {
      'save' => (
        say('Save where you are signed in'),
        say('It stays encrypted on this phone. The agent does not see it.'),
      ),
      'load' => (
        say('Use saved sign-ins'),
        say(
          'All agents of this phone are then signed in to these sites with the '
          'saved accounts.',
        ),
      ),
      _ => (
        say('Delete saved sign-ins'),
        say('The browser stays signed in where it is now.'),
      ),
    };
    return card(
      say,
      deed,
      operation: action,
      explanation: explanation,
      lines: [
        say('Name: {name}', {'name': quoted(_nameIn(args))}),
      ],
      canBeUndone: action == 'save' ? null : false,
      always: action == 'delete'
          ? null
          : (scope: 'sign-ins', label: say('saving and using sign-ins')),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final views = BrowserTool._viewsOf(request);
    final args = request.arguments;
    final action = args.choice('action', _actions);
    if (action == 'list') return ToolResult(text: await _list(request, views));
    final name = _nameIn(args);
    final conversation = BrowserTool._conversation(request);
    final memory = _pages.memoryOf(conversation);
    final pages = _pages.pagesOf(conversation);
    final keeper = _pages.keeperFor(views);
    switch (action) {
      case 'save':
        if (memory.sites.isEmpty) {
          throw const PhoneToolError(
            'Nothing was saved: no page was open in this chat. Open the site '
            'with browser_navigate first.',
          );
        }
        final (:sites, :silent, :others) = await request.wait(
          keeper.save(name, memory: memory, pages: pages),
        );
        if (sites.isEmpty) {
          throw const PhoneToolError(
            'Nothing was saved: the sites opened in this chat keep nothing in '
            'the browser. The user may not be signed in.',
          );
        }
        return ToolResult(
          text: [
            'Saved as "$name": ${_named(sites)}.',
            if (silent.isNotEmpty)
              'Only the cookies of ${_named(silent)}: no page of it is open, or '
                  'it did not answer. If the site keeps more, open it in a new '
                  'tab and save again.',
            if (others.isNotEmpty)
              'Saved there before and kept: ${_named(others)}.',
          ].join(' '),
        );
      case 'load':
        final loaded = await request.wait(
          keeper.load(name, memory: memory, now: request.clock.now()),
        );
        if (loaded == null) throw _unknown(name);
        return ToolResult(
          text: _loaded(name, loaded, hasPages: pages.isNotEmpty),
        );
      default:
        if (!await request.wait(views.signIns.delete(name))) {
          throw _unknown(name);
        }
        return ToolResult(
          text:
              '"$name" is deleted. The browser stays signed in where it is now.',
        );
    }
  }

  static PhoneToolError _unknown(String name) => PhoneToolError(
    'Nothing is saved as "$name". See browser_sign_ins with list.',
  );

  static String _loaded(
    String name,
    LoadedSignIns loaded, {
    required bool hasPages,
  }) {
    final (:sites, :ended, :silent, :refused) = loaded;
    return [
      if (sites.isNotEmpty) '"$name" is loaded: ${_named(sites)}.',
      if (ended.isNotEmpty)
        'What was saved has ended, so the user has to sign in again: '
            '${_named(ended)}.',
      if (silent.isNotEmpty)
        'Only cookies were saved for ${_named(silent)}. What the page itself '
            'keeps there was not changed and may belong to another account.',
      if (refused > 0)
        'The browser did not take $refused of the cookies, so the user may have '
            'to sign in again.',
      if (hasPages && sites.isNotEmpty)
        'Pages that are open still show what was before: open them again with '
            'browser_navigate.',
    ].join(' ');
  }

  static Future<String> _list(ToolRequest request, WebViews views) async {
    final all = await request.wait(views.signIns.all());
    if (all.isEmpty) return 'Nothing is saved.';
    return [
      for (final it in all)
        if (it.isReadable)
          '${it.name}: ${_named(it.sites)}; saved '
              '${request.zone.day(it.savedAt)}'
        else
          '${it.name}: cannot be read any more. It can only be deleted.',
    ].join('\n');
  }

  /// The hosts are chosen by the pages.
  static String _named(Iterable<String> sites) {
    final names = {for (final site in sites) oneLineOf(site, 100)};
    return names.length <= 20
        ? names.join(', ')
        : '${names.take(20).join(', ')} and ${names.length - 20} more';
  }
}
