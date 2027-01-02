import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../addresses/web_address.dart';
import 'address_guard.dart';
import 'safe_http_response.dart';
import 'shown_address.dart';

export 'safe_http_response.dart';

/// Resolves a host name. Injected in tests.
typedef HostResolver = Future<List<InternetAddress>> Function(String host);

/// Which addresses a request may reach.
sealed class Reach {
  const Reach();
}

/// Public servers only. The right choice for every URL a model names.
final class PublicReach extends Reach {
  const PublicReach();
}

/// The server at [origin], wherever it is, because the user configured it.
/// Redirects that leave it are limited to public servers again.
final class ConfiguredReach extends Reach {
  ConfiguredReach(Uri url) : origin = _originOf(url);

  final String origin;
}

String _originOf(Uri url) =>
    '${url.scheme.toLowerCase()}://${url.host.toLowerCase()}:${url.port}';

/// The one way tools reach the network.
///
/// The host is resolved here, every address is checked, and the connection goes
/// to the address that was checked, so a name that resolves differently a
/// moment later gains nothing. The certificate and the `Host` header still use
/// the name. Redirects are followed by hand and checked the same way.
final class SafeHttp {
  SafeHttp({
    HostResolver? resolve,
    this.userAgent = 'Mozilla/5.0 (compatible; FlutterClaw)',
    this.connectTimeout = const Duration(seconds: 10),
    SecurityContext? securityContext,
    this.isPublic = isPublicAddress,
  }) : _resolve = resolve ?? InternetAddress.lookup,
       _context = securityContext;

  static const int maxRedirects = 5;

  final String userAgent;
  final Duration connectTimeout;
  final HostResolver _resolve;
  final SecurityContext? _context;

  /// Decides which addresses anybody may reach. Only tests, whose servers live
  /// on this machine, replace it.
  final bool Function(InternetAddress address) isPublic;

  /// Connections to public servers and to configured ones are never pooled
  /// together: otherwise a request that may only reach public servers could
  /// reuse an open connection to a private one.
  HttpClient? _public;
  final Map<String, HttpClient> _configured = {};
  bool _isClosed = false;

  /// Sends a request and completes when the headers of the final response have
  /// arrived. The body must be read or cancelled.
  ///
  /// [credentials] are headers such as `Authorization`. Like every header
  /// except a few harmless ones they are only sent to the origin of [url],
  /// never along a redirect to another one.
  ///
  /// With [keepsToSite] a redirect to another site ends the request, because
  /// what is sent is meant for one site alone.
  Future<SafeHttpResponse> send(
    String method,
    Uri url, {
    required CancelToken cancel,
    Map<String, String> headers = const {},
    Map<String, String> credentials = const {},
    List<int>? body,
    Reach reach = const PublicReach(),
    bool followRedirects = true,
    bool keepsToSite = false,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = cancel.child();
    final timer = Timer(timeout, () => deadline.cancel(_timedOut));
    try {
      return await deadline.race(
        _follow(
          method.toUpperCase(),
          url,
          headers: {
            ..._checkedHeaders(headers),
            ..._checkedHeaders(credentials),
          },
          body: body,
          reach: reach,
          followRedirects: followRedirects,
          keepsToSite: keepsToSite,
          cancel: deadline,
          lifetime: cancel,
        ),
      );
    } on CancelledException {
      cancel.throwIfCancelled();
      throw SafeHttpException(
        '${_shown(url)} did not answer within ${timeout.inSeconds} seconds.',
      );
    } finally {
      timer.cancel();
      deadline.dispose();
    }
  }

  static const String _timedOut = 'timeout';

  Future<SafeHttpResponse> _follow(
    String method,
    Uri url, {
    required Map<String, String> headers,
    required List<int>? body,
    required Reach reach,
    required bool followRedirects,
    required bool keepsToSite,
    required CancelToken cancel,
    required CancelToken lifetime,
  }) async {
    var current = url;
    var currentMethod = method;
    var currentHeaders = headers;
    var currentBody = body;
    final cookies = <({Uri from, String value})>[];
    for (var hop = 0; ; hop++) {
      final HttpClientResponse response;
      try {
        response = await _sendOnce(
          currentMethod,
          current,
          headers: currentHeaders,
          body: currentBody,
          reach: reach,
          cancel: cancel,
          lifetime: lifetime,
        );
      } on SafeHttpException catch (error) {
        throw hop == 0
            ? error
            : SafeHttpException(error.message, quotesOthers: true);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!followRedirects ||
          !_redirects.contains(response.statusCode) ||
          location == null) {
        return SafeHttpResponse(
          current,
          response,
          lifetime,
          cookiesOnTheWay: cookies,
        );
      }
      for (final value
          in response.headers[HttpHeaders.setCookieHeader] ??
              const <String>[]) {
        cookies.add((from: current, value: value));
      }
      // The body of a redirect is of no interest; closing the connection is
      // cheaper than reading it.
      unawaited(response.listen(null).cancel());
      if (hop == maxRedirects) {
        throw SafeHttpException(
          '${_shown(url)} redirects too often.',
          wasAnswered: true,
        );
      }
      final Uri next;
      try {
        next = current.resolve(location);
      } on FormatException {
        throw SafeHttpException(
          '${_shown(url)} redirects to a broken URL.',
          wasAnswered: true,
        );
      }
      if (keepsToSite && WebAddress.siteOf(next) != WebAddress.siteOf(url)) {
        // Without the address: what somebody else has put together from ours
        // must not look like one that was given.
        throw SafeHttpException(
          '${_shown(url)} sends the request on to ${next.host}, another site. '
          'It was not followed there, because the address was allowed for one '
          'site only.',
          wasAnswered: true,
          quotesOthers: true,
        );
      }
      final staysHome = _originOf(next) == _originOf(current);
      final keepsMethod =
          response.statusCode == 307 || response.statusCode == 308;
      if (keepsMethod) {
        if (!staysHome && currentBody != null) {
          // The user agreed to send this data to one server, not to another.
          throw SafeHttpException(
            '${_shown(url)} wants the data to be sent to ${next.host} instead. '
            'Send it there directly if that is intended.',
            wasAnswered: true,
            quotesOthers: true,
          );
        }
      } else if (currentMethod != 'GET' && currentMethod != 'HEAD') {
        currentMethod = 'GET';
        currentBody = null;
        currentHeaders = {
          for (final MapEntry(:key, :value) in currentHeaders.entries)
            if (!key.startsWith('content-')) key: value,
        };
      }
      if (!staysHome) {
        currentHeaders = {
          for (final MapEntry(:key, :value) in currentHeaders.entries)
            if (_harmlessHeaders.contains(key)) key: value,
        };
      }
      current = next;
    }
  }

  Future<HttpClientResponse> _sendOnce(
    String method,
    Uri url, {
    required Map<String, String> headers,
    required List<int>? body,
    required Reach reach,
    required CancelToken cancel,
    required CancelToken lifetime,
  }) async {
    final isTrusted = switch (reach) {
      PublicReach() => false,
      ConfiguredReach(:final origin) => origin == _originOf(url),
    };
    final refusal = refusalOfUrl(url, isTrusted: isTrusted);
    if (refusal != null) throw SafeHttpException(refusal, wasSent: false);
    if (_isClosed) {
      throw const SafeHttpException('Shutting down.', wasSent: false);
    }

    final origin = _originOf(url);
    final client = isTrusted
        ? _configured.putIfAbsent(origin, () => _newClient(trusted: true))
        : _public ??= _newClient(trusted: false);

    HttpClientRequest? request;
    // Cancelling must also end a body that is still being read, which is why
    // the listener stays on the caller's token after the headers arrived.
    void Function()? stopListening;
    try {
      request = await client.openUrl(method, url);
      final opened = request;
      cancel.throwIfCancelled();
      stopListening = cancel.onCancel((_) => opened.abort());
      request
        ..followRedirects = false
        ..persistentConnection = true;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      return await request.close();
    } on SafeHttpException {
      rethrow;
    } on CancelledException {
      request?.abort();
      rethrow;
    } on TlsException {
      throw SafeHttpException(
        'The certificate of ${url.host} is not valid.',
        wasSent: false,
      );
    } on SocketException catch (error) {
      cancel.throwIfCancelled();
      throw SafeHttpException(
        'Could not connect to ${url.host}: ${_reason(error)}.',
        wasSent: request != null,
      );
    } on Exception {
      request?.abort();
      cancel.throwIfCancelled();
      throw SafeHttpException(
        '${_shown(url)} closed the connection or sent an invalid answer.',
      );
    } finally {
      stopListening?.call();
    }
  }

  HttpClient _newClient({required bool trusted}) {
    final client = HttpClient(context: _context)
      ..autoUncompress = true
      ..idleTimeout = const Duration(seconds: 5)
      ..connectionTimeout = connectTimeout + const Duration(seconds: 5)
      // A proxy would resolve the name again, out of our sight.
      ..findProxy = (_) => 'DIRECT';
    client.connectionFactory = (url, proxyHost, proxyPort) async =>
        _connect(url, trusted: trusted);
    return client;
  }

  /// Opens a connection to a checked address of the host of [url].
  ConnectionTask<Socket> _connect(Uri url, {required bool trusted}) {
    ConnectionTask<Socket>? attempt;
    var isCancelled = false;

    Future<Socket> open() async {
      final addresses = await _checkedAddresses(url.host, trusted: trusted);
      SocketException? lastError;
      for (final address in addresses) {
        if (isCancelled) break;
        try {
          final task = await Socket.startConnect(address, url.port);
          attempt = task;
          if (isCancelled) task.cancel();
          final socket = await task.socket.timeout(
            connectTimeout,
            onTimeout: () {
              task.cancel();
              throw const SocketException('Connection timed out');
            },
          );
          if (url.scheme != 'https') return socket;
          try {
            return await SecureSocket.secure(
              socket,
              host: url.host,
              context: _context,
            ).timeout(connectTimeout);
          } on Object {
            socket.destroy();
            rethrow;
          }
        } on SocketException catch (error) {
          lastError = error;
        }
      }
      throw lastError ?? const SocketException('Connection cancelled');
    }

    // It can fail before the client gets to listen to it, which would count as
    // an error nobody handles. The client still sees it.
    final socket = open()..ignore();
    return ConnectionTask.fromSocket(socket, () {
      isCancelled = true;
      attempt?.cancel();
    });
  }

  Future<List<InternetAddress>> _checkedAddresses(
    String host, {
    required bool trusted,
  }) async {
    final literal = InternetAddress.tryParse(host);
    final addresses = literal != null ? [literal] : await _resolve(host);
    if (addresses.isEmpty) {
      throw const SocketException('No address found');
    }
    for (final address in addresses) {
      // One bad address condemns the name: which one is used is up to luck.
      if (isMetadataAddress(address) || !(trusted || isPublic(address))) {
        throw const SafeHttpException(localTargetMessage, wasSent: false);
      }
    }
    return addresses;
  }

  /// Closes every connection, also those in use.
  void close() {
    _isClosed = true;
    _public?.close(force: true);
    for (final client in _configured.values) {
      client.close(force: true);
    }
    _configured.clear();
  }

  static const Set<int> _redirects = {301, 302, 303, 307, 308};

  static const Set<String> _harmlessHeaders = {
    'accept',
    'accept-language',
    'content-type',
  };

  /// Whether a header can be sent as somebody gives it.
  static bool canSend(String name, String value) =>
      _headerName.hasMatch(name.toLowerCase()) &&
      !isManaged(name) &&
      _headerValue.hasMatch(value);

  /// Whether the header [name] belongs to the connection.
  static bool isManaged(String name) =>
      _managedHeaders.contains(name.toLowerCase());

  static Map<String, String> _checkedHeaders(Map<String, String> headers) {
    final checked = <String, String>{};
    headers.forEach((name, value) {
      final key = name.toLowerCase();
      if (!_headerName.hasMatch(key) || _managedHeaders.contains(key)) {
        throw SafeHttpException(
          'The header "$name" cannot be set.',
          wasSent: false,
        );
      }
      if (!_headerValue.hasMatch(value)) {
        throw SafeHttpException(
          'The header "$key" has characters that headers cannot have. Only '
          'plain ASCII is possible.',
          wasSent: false,
        );
      }
      checked[key] = value;
    });
    return checked;
  }

  static final RegExp _headerName = RegExp(r"^[a-z0-9!#$%&'*+.^_`|~-]+$");
  static final RegExp _headerValue = RegExp(r'^[\t\x20-\x7e]*$');
  static const Set<String> _managedHeaders = {
    'host',
    'content-length',
    'transfer-encoding',
    'connection',
    'upgrade',
    'proxy-authorization',
    'proxy-connection',
    'te',
    'trailer',
    'expect',
  };

  static String _reason(SocketException error) {
    final text = error.osError?.message ?? error.message;
    return text.isEmpty ? 'no connection' : text;
  }

  /// A URL without its query, which may hold private data, and without a key.
  static String _shown(Uri url) {
    final Uri(:scheme, :host, :path) = shownAddress(url);
    return '$scheme://$host$path';
  }
}
