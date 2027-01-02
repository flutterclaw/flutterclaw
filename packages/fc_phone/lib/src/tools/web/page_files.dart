import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/web_view.dart';
import '../support/tool_error.dart';
import 'page_sites.dart';
import 'web_addresses.dart';

/// Gets a file as the page that links to it would: with the cookies that the
/// browser has for the address of the file.
///
/// The system says which cookies an address gets, and it is asked again at each
/// redirect. So nothing that is for one site goes on to another one. No cookie is
/// in an error.
final class PageFiles {
  PageFiles(this._addresses, {SafeHttp? http}) : _http = http ?? SafeHttp();

  static const int _maxRedirects = 10;

  final WebAddresses _addresses;
  final SafeHttp _http;

  /// Asks for [address] in the name of the browser that has [page] open.
  /// [isSignedInAt] says where cookies may go along.
  Future<SafeHttpResponse> open(
    Uri address, {
    required Uri page,
    required String userAgent,
    required WebCookies cookies,
    required bool Function(Uri address) isSignedInAt,
    required DateTime now,
    required CancelToken cancel,
  }) async {
    var current = address;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (await refusalOf(current) case final refusal?) {
        throw PhoneToolError(
          hop == 0
              ? refusal
              : '${address.host} leads on to ${_shown(current)}. $refusal',
          wasExecuted: hop > 0,
        );
      }
      final cookie = isSignedInAt(current)
          ? await _cookiesFor(current, cookies, now)
          : '';
      cancel.throwIfCancelled();
      final response = await _http.send(
        'GET',
        current,
        cancel: cancel,
        headers: {
          'accept': '*/*',
          'user-agent': userAgent,
          'referer': ?_refererOf(page, current),
        },
        credentials: {if (cookie.isNotEmpty) 'cookie': cookie},
        followRedirects: false,
        reach: _addresses.isAllowedByUser(current.host, current.port)
            ? ConfiguredReach(current)
            : const PublicReach(),
      );
      final location = response.header('location');
      if (!_redirects.contains(response.status) || location == null) {
        return response;
      }
      response.discard();
      try {
        current = current.resolve(location);
      } on FormatException {
        throw PhoneToolError(
          '${current.host} redirects to a broken address.',
          wasExecuted: true,
        );
      }
    }
    throw PhoneToolError(
      '${address.host} redirects too often. It may want a sign-in.',
      wasExecuted: true,
    );
  }

  void close() => _http.close();

  /// Why no file can be got from [address], or null when one can.
  Future<String?> refusalOf(Uri address) async => switch (address) {
    Uri(scheme: 'https') when address.userInfo.isEmpty =>
      await _addresses.refusalOf(address),
    Uri(scheme: 'http' || 'https') =>
      'Files are only saved from plain https addresses, because the sign-in of '
          'the user goes along. web_download gets those that are open to '
          'everybody.',
    _ =>
      'This file has no address: the page makes it itself. It cannot be saved '
          'here. Look for another link to it, or tell the user to get it in '
          'their own browser.',
  };

  static Future<String> _cookiesFor(
    Uri address,
    WebCookies store,
    DateTime now,
  ) async {
    final List<WebCookie> found;
    try {
      found = await store.of(address);
    } on Exception {
      // Without its words, which could repeat what it was about.
      throw const PhoneToolError(
        'The browser did not say how the user is signed in there. Try again.',
      );
    }
    return [
      for (final it in found)
        // iOS also gives those for other paths, and Android none of them.
        if (_isBelow(address.path, it.path) &&
            !(it.expires?.isBefore(now) ?? false) &&
            _sendable.hasMatch('${it.name}=${it.value}'))
          '${it.name}=${it.value}',
    ].join('; ');
  }

  static bool _isBelow(String asked, String path) =>
      !path.startsWith('/') ||
      path == '/' ||
      asked == path ||
      asked.startsWith(path.endsWith('/') ? path : '$path/');

  static final RegExp _sendable = RegExp(r'^[\x20-\x3a\x3c-\x7e]+$');

  /// What a browser says by itself: the whole address only to the same server.
  static String? _refererOf(Uri page, Uri address) {
    if (!page.isScheme('https') || page.host.isEmpty) return null;
    final server = Uri(
      scheme: page.scheme,
      host: page.host,
      port: page.hasPort ? page.port : null,
      path: '/',
    );
    return hostAndPort(page) == hostAndPort(address)
        ? server
              .replace(
                path: page.path,
                query: page.hasQuery ? page.query : null,
              )
              .toString()
        : '$server';
  }

  static String _shown(Uri address) => switch (address.host.length) {
    0 => 'an address that is not of the web',
    > 100 => 'another server',
    _ => address.host,
  };

  static const Set<int> _redirects = {301, 302, 303, 307, 308};
}
