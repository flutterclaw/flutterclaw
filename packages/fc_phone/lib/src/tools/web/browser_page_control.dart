part of 'browser_page.dart';

/// What the model sets up, and what it does past the elements.
extension PageControl on BrowserPage {
  /// Presses a key in [ref], or where the page has its attention.
  Future<void> press(String? ref, PageKey key, CancelToken cancel) async {
    cancel.throwIfCancelled();
    _heard.clear();
    final args = {
      'key': key.name,
      'ctrl': key.hasControl,
      'shift': key.hasShift,
      'alt': key.hasAlt,
      'meta': key.hasMeta,
    };
    await (ref == null ? _ask('press', args) : _askAbout(ref, 'press', args));
    await _view.settled();
  }

  /// Puts a mouse over the element.
  Future<void> hover(String ref) async {
    _heard.clear();
    final answer = await _askAbout(ref, 'hover');
    if (answer.flag('isHidden')) throw PhoneToolError('$ref cannot be seen.');
    await _view.settled();
  }

  PageDress get worn => _dress;

  /// Goes on with an empty page that is like [dress]. [site] is the host a user
  /// agent was made up for.
  Future<void> dress(PageDress dress, {String? site}) async {
    _seen = null;
    await _view.dress(dress);
    _dress = dress;
    _dressedFor = site;
  }

  /// Takes over how [other] was set up, which was opened before in this task.
  Future<void> dressLike(BrowserPage other) =>
      dress(other._dress, site: other._dressedFor);

  /// Lets [script] run in every document of [site] from now on, or nothing any
  /// more. One [name] has one script.
  Future<void> startWith(String site, String name, String? script) {
    final key = '$name $site';
    return _starting.run(() async {
      final starts = {..._starts}..remove(key);
      if (script != null) starts[key] = onlyAt(site, script);
      await _view.startWith([..._waiting, ...starts.values]);
      _starts = starts;
    });
  }

  /// Lets every site of [waiting] get what waits for it when it is opened, and
  /// no other site.
  Future<void> awaitSites(Map<String, WaitingStorage> waiting) =>
      _starting.run(() async {
        if (waiting.isEmpty && _waiting.isEmpty) return;
        final scripts = [for (final it in waiting.values) it.script];
        await _view.startWith([...scripts, ..._starts.values]);
        _waiting = scripts;
      });

  /// Whether the script of a [WaitingStorage] with this [mark] has run here.
  Future<bool> hasMark(String mark) async =>
      (await storage('session', name: mark)).integer('count') == 1;

  Future<void> dropMark(String mark) =>
      storage('session', name: mark, isRemoved: true);

  /// All that the open page keeps in `localStorage`, and the site it is from.
  /// Null when the page has just become another one.
  Future<KeptStorage?> keptStorage() async {
    final answer = await _ask('storage', {'isAll': true});
    final origin = answer.str('origin');
    if (origin == null || origin != originOf(address)) return null;
    return (
      origin: origin,
      items: {
        for (final item in answer.list('items'))
          if (item case [final String name, final String value]) name: value,
      },
    );
  }

  /// Runs [script] as one of the page and returns what it returns.
  Future<String> runScript(String site, String script) async {
    await _checkAddress();
    _heard.clear();
    final answer = asJsonMap(await _view.runInPage(answering(site, script)));
    if (answer == null) {
      throw const PhoneFailed('The script gave no answer.');
    }
    if (answer.flag('isElsewhere')) throw PhoneToolError(_moved(site));
    if (answer.str('error') case final error?) {
      throw PhoneToolError('The script failed: ${oneLineOf(error, 1000)}');
    }
    await _view.settled();
    return answer.str('text') ?? '';
  }

  /// Throws when the open page is not one of [site], which is what the user was
  /// told.
  Future<void> checkSite(String site) async {
    await _checkAddress();
    if (plainHost(host) != site) throw PhoneToolError(_moved(site));
  }

  String _moved(String site) =>
      'The open page is from ${oneLineOf(host, 100)}, not from '
      '${oneLineOf(site, 100)}. Nothing was done.';

  Future<List<WebCookie>> cookies() => _view.cookies();

  Future<void> setCookie(WebCookie cookie) async {
    if (!await _view.setCookie(cookie)) {
      throw const PhoneToolError('The browser did not take this cookie.');
    }
  }

  Future<void> deleteCookie(WebCookie cookie) => _view.deleteCookie(cookie);

  /// What the site keeps in the page, as [where] `storage` or `session` says.
  Future<JsonMap> storage(
    String where, {
    String? name,
    String? value,
    bool isRemoved = false,
  }) => _ask('storage', {
    'where': where,
    'name': ?name,
    'value': ?value,
    'isRemoved': isRemoved,
  });
}
