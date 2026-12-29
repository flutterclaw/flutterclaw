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

  /// [site] is the host a user agent was made up for.
  Future<void> dress(PageDress dress, {String? site}) async {
    await _view.dress(dress);
    _dress = dress;
    _dressedFor = site;
  }

  /// Takes over how [other] was set up, which was opened before in this task.
  Future<void> dressLike(BrowserPage other) =>
      dress(other._dress, site: other._dressedFor);

  /// Loads the page again, so that what was set counts for it.
  Future<void> reload(CancelToken cancel) async {
    if (address case final address?) await go(address, cancel);
  }

  /// Lets [script] run in every document of [site] from now on, or nothing any
  /// more. One [name] has one script.
  Future<void> startWith(String site, String name, String? script) async {
    final key = '$name $site';
    final before = _starts[key];
    if (script == null) {
      _starts.remove(key);
    } else {
      _starts[key] = onlyAt(site, script);
    }
    try {
      await _view.startWith(_starts.values.toList());
    } on Object {
      if (before == null) {
        _starts.remove(key);
      } else {
        _starts[key] = before;
      }
      rethrow;
    }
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
