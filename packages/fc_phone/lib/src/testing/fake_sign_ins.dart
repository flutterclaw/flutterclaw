import 'dart:convert';

import '../phone/phone_error.dart';
import '../phone/sign_ins.dart';
import '../phone/web_view.dart';
import 'fake_control.dart';

/// The cookies of all pages, told apart as a browser does: each belongs to a
/// host or a domain, and to a path.
final class FakeWebCookies implements WebCookies {
  FakeWebCookies(this._control);

  final FakeControl _control;
  final List<({String host, WebCookie cookie})> _jar = [];

  /// Names that the system does not take.
  final Set<String> refused = {};

  /// All there are, whatever they are for.
  List<WebCookie> get all => [for (final it in _jar) it.cookie];

  void clear() => _jar.clear();

  @override
  Future<List<WebCookie>> of(Uri page) async {
    await _control.enter('cookies.of', arguments: {'page': page});
    return [
      for (final (:host, :cookie) in _jar)
        if (_isFor(page.host, host, cookie) &&
            _isBelow(page.path, cookie.path) &&
            (!cookie.isSecure || page.isScheme('https')))
          cookie,
    ];
  }

  static bool _isFor(String asked, String host, WebCookie cookie) =>
      switch (cookie.domain) {
        final domain? => asked == domain || asked.endsWith('.$domain'),
        null => asked == host,
      };

  static bool _isBelow(String asked, String path) =>
      asked == path ||
      asked.startsWith(path.endsWith('/') ? path : '$path/') ||
      path == '/';

  @override
  Future<bool> set(Uri page, WebCookie cookie) async {
    await _control.enter('cookies.set', arguments: {'page': page});
    if (refused.contains(cookie.name)) return false;
    _remove(page.host, cookie);
    _jar.add((host: page.host, cookie: cookie));
    return true;
  }

  @override
  Future<void> delete(Uri page, WebCookie cookie) async {
    await _control.enter('cookies.delete', arguments: {'page': page});
    _remove(page.host, cookie);
  }

  void _remove(String host, WebCookie cookie) => _jar.removeWhere(
    (it) =>
        it.cookie.name == cookie.name &&
        it.cookie.path == cookie.path &&
        it.cookie.domain == cookie.domain &&
        (cookie.domain != null || it.host == host),
  );
}

/// Keeps what it gets as JSON, as the real one does before it encrypts it.
final class FakeSignInShelf implements SignInShelf {
  FakeSignInShelf(this._control);

  final FakeControl _control;
  final Map<String, ({DateTime savedAt, String json})> saved = {};

  /// Names whose key is gone.
  final Set<String> unreadable = {};

  void clear() {
    saved.clear();
    unreadable.clear();
  }

  @override
  Future<List<SavedSignIns>> all() async {
    await _control.enter('signIns.all');
    return [
      for (final name in saved.keys.toList()..sort())
        SavedSignIns(
          name,
          savedAt: saved[name]!.savedAt,
          sites: unreadable.contains(name)
              ? const []
              : [for (final site in _read(name).sites) site.host],
          isReadable: !unreadable.contains(name),
        ),
    ];
  }

  SignIns _read(String name) =>
      SignIns.fromJson(jsonDecode(saved[name]!.json) as Map<String, Object?>);

  @override
  Future<void> save(String name, SignIns signIns) async {
    await _control.enter('signIns.save', arguments: {'name': name});
    if (!saved.containsKey(name) && saved.length >= SignInShelf.mostNames) {
      throw const PhoneFailed('There are too many.');
    }
    final json = jsonEncode(signIns.toJson());
    if (json.length > SignInShelf.mostBytes) {
      throw const PhoneFailed('It is too much.');
    }
    unreadable.remove(name);
    saved[name] = (savedAt: _control.clock.now(), json: json);
  }

  @override
  Future<SignIns?> read(String name) async {
    await _control.enter('signIns.read', arguments: {'name': name});
    if (!saved.containsKey(name)) return null;
    if (unreadable.contains(name)) {
      throw const PhoneFailed('It cannot be read any more.');
    }
    return _read(name);
  }

  @override
  Future<bool> delete(String name) async {
    await _control.enter('signIns.delete', arguments: {'name': name});
    unreadable.remove(name);
    return saved.remove(name) != null;
  }
}
