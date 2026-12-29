import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'web_view.dart';

/// Sign-ins of the browser that were put aside under a name.
///
/// Whoever has them can use the sites as the user, so they are encrypted with a
/// key in the keychain and are in no backup. No error here says what is in them.
abstract interface class SignInShelf {
  /// Of all names, in their order. Those that cannot be read any more are there
  /// too, to be deleted.
  Future<List<SavedSignIns>> all();

  /// Takes the place of what was saved under [name]. Throws a [PhoneFailed] when
  /// it is more than [mostBytes], or when there are [mostNames] others.
  Future<void> save(String name, SignIns signIns);

  /// Null when nothing has this name. Throws a [PhoneFailed] when it cannot be
  /// read.
  Future<SignIns?> read(String name);

  /// False when nothing had this name.
  Future<bool> delete(String name);

  /// For one name, as JSON.
  static const int mostBytes = 5 * 1024 * 1024;
  static const int mostNames = 30;

  static final RegExp _name = RegExp(r'^[a-zA-Z0-9_-]{1,50}$');

  /// Whether [text] can be a name. It becomes that of a file.
  static bool isName(String text) => _name.hasMatch(text);
}

/// What is known of a name without looking at what is saved there.
@immutable
final class SavedSignIns {
  const SavedSignIns(
    this.name, {
    required this.savedAt,
    this.sites = const [],
    this.isReadable = true,
  });

  final String name;
  final DateTime savedAt;

  /// Such as `shop.com`.
  final List<String> sites;

  /// False when the key is gone, as after the phone was restored.
  final bool isReadable;
}

/// By what some sites know the user.
@immutable
final class SignIns {
  const SignIns(this.sites);

  factory SignIns.fromJson(JsonMap json) => SignIns([
    for (final site in json.objects('sites')) ?SiteSignIn._fromJson(site),
  ]);

  final List<SiteSignIn> sites;

  /// Holds secrets.
  JsonMap toJson() => {
    'sites': [for (final site in sites) site._toJson()],
  };
}

@immutable
final class SiteSignIn {
  const SiteSignIn(this.origin, {this.cookies = const [], this.storage});

  /// Such as `https://shop.com`, which is what a browser tells sites apart by.
  final String origin;
  final List<WebCookie> cookies;

  /// What it kept in `localStorage`. Null when no page of it was open to tell.
  final Map<String, String>? storage;

  /// Such as `shop.com`, for people.
  String get host => origin.substring(origin.indexOf('://') + 3);

  static SiteSignIn? _fromJson(JsonMap json) {
    final origin = originOf(Uri.tryParse(json.str('origin') ?? ''));
    if (origin == null) return null;
    return SiteSignIn(
      origin,
      cookies: [for (final it in json.objects('cookies')) ?_cookieFrom(it)],
      storage: switch (json.object('storage')) {
        final kept? => {
          for (final MapEntry(:key, :value) in kept.entries)
            if (value is String) key: value,
        },
        null => null,
      },
    );
  }

  JsonMap _toJson() => {
    'origin': origin,
    'cookies': [for (final cookie in cookies) _jsonOf(cookie)],
    'storage': ?storage,
  };

  static JsonMap _jsonOf(WebCookie it) => {
    'name': it.name,
    'value': it.value,
    'domain': ?it.domain,
    'path': it.path,
    'expires': ?it.expires?.millisecondsSinceEpoch,
    if (it.isSecure) 'secure': true,
    if (it.isHttpOnly) 'http_only': true,
    'same_site': ?it.sameSite?.name,
  };

  /// What ends a part of a cookie, so that none can say more than it has fields
  /// for.
  static final RegExp _end = RegExp(r'[\x00-\x1f\x7f;]');

  /// Browsers refuse such names without the attribute, which old Android does
  /// not tell.
  static final RegExp _secureName = RegExp('^__(Secure|Host)-');

  static WebCookie? _cookieFrom(JsonMap json) {
    final name = json.str('name') ?? '';
    final value = json.str('value') ?? '';
    final domain = json.text('domain');
    final path = json.text('path') ?? '/';
    if (name.isEmpty || '$name$value$domain$path'.contains(_end)) return null;
    return WebCookie(
      name: name,
      value: value,
      domain: domain,
      path: path,
      expires: switch (json.integer('expires')) {
        final time? => DateTime.fromMillisecondsSinceEpoch(time, isUtc: true),
        null => null,
      },
      isSecure: json.flag('secure') || name.startsWith(_secureName),
      isHttpOnly: json.flag('http_only'),
      sameSite: SameSite.values.asNameMap()[json.str('same_site')],
    );
  }
}

/// `https://shop.com` for a page of that site. Null for what is not from a
/// server.
String? originOf(Uri? address) =>
    address != null &&
        const {'http', 'https'}.contains(address.scheme) &&
        address.host.isNotEmpty
    ? address.origin
    : null;
