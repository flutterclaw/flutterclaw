import 'package:fc_phone/fc_phone.dart' show SameSite, WebCookie, WebCookies;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The cookies that all pages share, as the plugin has them.
final class PageCookies implements WebCookies {
  PageCookies({required this.isAndroid});

  final bool isAndroid;
  final CookieManager _manager = CookieManager.instance();

  /// Those that are sent to the host of [page]. On iOS the plugin also gives
  /// those of a site whose name is the end of this one.
  @override
  Future<List<WebCookie>> of(Uri page) async => [
    for (final cookie in await _manager.getCookies(url: WebUri.uri(page)))
      if (_isFor(page.host, cookie.domain))
        WebCookie(
          name: cookie.name,
          value: '${cookie.value ?? ''}',
          domain: switch (cookie.domain) {
            final domain? when domain.startsWith('.') => domain.substring(1),
            _ => null,
          },
          path: cookie.path ?? '/',
          expires: switch (cookie.expiresDate) {
            final time? => DateTime.fromMillisecondsSinceEpoch(
              time,
              isUtc: true,
            ),
            _ => null,
          },
          isSecure: cookie.isSecure ?? false,
          isHttpOnly: cookie.isHttpOnly ?? false,
          sameSite: _sameSite[cookie.sameSite],
        ),
  ];

  /// With a dot in front a domain stands for all hosts below it, without one
  /// for itself. Old Android says no domain at all and gives only the right ones.
  static bool _isFor(String host, String? domain) =>
      domain == null ||
      host == domain ||
      domain.startsWith('.') &&
          (host == domain.substring(1) || host.endsWith(domain));

  @override
  Future<bool> set(Uri page, WebCookie cookie) =>
      _set(page, cookie, cookie.domain);

  Future<bool> _set(Uri page, WebCookie cookie, String? domain) =>
      _manager.setCookie(
        url: WebUri.uri(page),
        name: cookie.name,
        value: cookie.value,
        path: cookie.path,
        // Android tells the one from the other by whether there is a domain.
        domain: isAndroid
            ? domain
            : domain == null
            ? page.host
            : '.$domain',
        expiresDate: cookie.expires?.millisecondsSinceEpoch,
        isSecure: cookie.isSecure,
        isHttpOnly: cookie.isHttpOnly,
        sameSite: _sameSite.entries
            .where((it) => it.value == cookie.sameSite)
            .firstOrNull
            ?.key,
      );

  static final Map<HTTPCookieSameSitePolicy, SameSite> _sameSite = {
    HTTPCookieSameSitePolicy.NONE: SameSite.none,
    HTTPCookieSameSitePolicy.LAX: SameSite.lax,
    HTTPCookieSameSitePolicy.STRICT: SameSite.strict,
  };

  @override
  Future<void> delete(Uri page, WebCookie cookie) async {
    if (!isAndroid) {
      await _manager.deleteCookie(
        url: WebUri.uri(page),
        name: cookie.name,
        path: cookie.path,
        domain: cookie.domain == null ? page.host : '.${cookie.domain}',
      );
      return;
    }
    // One that is over takes its place. The plugin deletes in the same way, but
    // not as secure, which some cookies have to be.
    final over = WebCookie(
      name: cookie.name,
      path: cookie.path,
      expires: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
      isSecure: cookie.isSecure || page.isScheme('https'),
      isHttpOnly: cookie.isHttpOnly,
    );
    await _set(page, over, cookie.domain);
    if (cookie.domain != null) return;
    // Old Android does not say for which domain it was.
    final parts = page.host.split('.');
    for (var i = 0; i < parts.length - 1; i++) {
      await _set(page, over, parts.sublist(i).join('.'));
    }
  }
}
