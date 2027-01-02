import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

/// A request that was refused or failed, with a sentence that is safe to hand
/// to the model.
final class SafeHttpException implements Exception {
  const SafeHttpException(
    this.message, {
    this.wasSent = true,
    this.wasAnswered = false,
    this.quotesOthers = false,
  });

  final String message;

  /// False when nothing left the phone.
  final bool wasSent;

  /// Whether an answer came, of which [message] says why it does not help.
  final bool wasAnswered;

  /// Whether [message] names an address that a server has chosen.
  final bool quotesOthers;

  @override
  String toString() => 'SafeHttpException: $message';
}

/// The answer to a request of `SafeHttp`.
final class SafeHttpResponse {
  SafeHttpResponse(
    this.url,
    this._response,
    this._cancel, {
    this.cookiesOnTheWay = const [],
  });

  /// Where the answer came from, after redirects.
  final Uri url;
  final HttpClientResponse _response;
  final CancelToken _cancel;

  int get status => _response.statusCode;

  bool get isOk => status >= 200 && status < 300;

  /// Media type in lowercase and without parameters; empty when unknown.
  String get mimeType {
    final type = _response.headers.value(HttpHeaders.contentTypeHeader) ?? '';
    return type.split(';').first.trim().toLowerCase();
  }

  /// The charset the server named, in lowercase.
  String? get charset => _charset
      .firstMatch(_response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
      ?.group(1)
      ?.toLowerCase();

  /// The value of a header, or null. Several values are joined by commas.
  String? header(String name) => _response.headers[name]?.join(', ');

  /// The `Set-Cookie` headers of the redirects before this answer, in the order
  /// they came. Many sign-ins set their cookie there and nowhere else.
  final List<({Uri from, String value})> cookiesOnTheWay;

  /// The `Set-Cookie` headers of this answer, one for each cookie: their values
  /// have commas of their own.
  List<String> get cookies =>
      _response.headers[HttpHeaders.setCookieHeader] ?? const [];

  /// Header names in lowercase with their values.
  Map<String, String> get headers {
    final all = <String, String>{};
    _response.headers.forEach((name, values) => all[name] = values.join(', '));
    return all;
  }

  /// The body as it arrives. Ends with an error when the request is cancelled.
  Stream<List<int>> get body {
    final controller = StreamController<List<int>>(sync: true);
    late final StreamSubscription<List<int>> subscription;
    void Function()? stopListening;
    controller
      ..onListen = () {
        subscription = _response.listen(
          controller.add,
          onError: (Object error, StackTrace stack) {
            controller.addError(
              const SafeHttpException('The connection broke.'),
              stack,
            );
          },
          onDone: () {
            stopListening?.call();
            unawaited(controller.close());
          },
        );
        stopListening = _cancel.onCancel((reason) {
          unawaited(subscription.cancel());
          if (controller.isClosed) return;
          controller.addError(CancelledException(reason));
          unawaited(controller.close());
        });
      }
      ..onPause = (() => subscription.pause())
      ..onResume = (() => subscription.resume())
      ..onCancel = () {
        stopListening?.call();
        return subscription.cancel();
      };
    return controller.stream;
  }

  /// Reads at most [maxBytes] of the body, after decompression, and drops the
  /// connection when there is more.
  Future<({Uint8List bytes, bool wasCut})> read({
    required int maxBytes,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final bytes = BytesBuilder(copy: false);
    final done = Completer<bool>();
    final subscription = body.listen(null);
    subscription
      ..onData((chunk) {
        if (done.isCompleted) return;
        final room = maxBytes - bytes.length;
        if (chunk.length > room) {
          bytes.add(chunk.sublist(0, room));
          done.complete(true);
        } else {
          bytes.add(chunk);
        }
      })
      ..onError((Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      })
      ..onDone(() {
        if (!done.isCompleted) done.complete(false);
      });
    try {
      final wasCut = await done.future.timeout(
        timeout,
        onTimeout: () => throw SafeHttpException(
          '${url.host} stopped sending before the answer was complete.',
        ),
      );
      return (bytes: bytes.takeBytes(), wasCut: wasCut);
    } finally {
      unawaited(subscription.cancel());
    }
  }

  /// Drops the connection without reading the body.
  void discard() => unawaited(_response.listen(null).cancel());

  static final RegExp _charset = RegExp(
    '''charset\\s*=\\s*["']?([A-Za-z0-9_.:-]+)''',
    caseSensitive: false,
  );
}

/// Decodes text in the encodings Dart knows. Others are read as UTF-8, with
/// replacement characters where that fails.
String decodeText(List<int> bytes, String? charset) => switch (charset) {
  // Browsers read all of these as Windows-1252, and so do the pages mean it.
  'iso-8859-1' ||
  'latin1' ||
  'windows-1252' ||
  'us-ascii' ||
  'iso-8859-15' => String.fromCharCodes(
    bytes.map(
      (byte) => byte < 0x80 || byte > 0x9f
          ? byte
          : _windows1252.codeUnitAt(byte - 0x80),
    ),
  ),
  _ => utf8.decode(bytes, allowMalformed: true),
};

/// Characters 0x80 to 0x9f, where Windows-1252 differs from Latin-1.
const String _windows1252 =
    '\u20ac\u0081\u201a\u0192\u201e\u2026\u2020\u2021'
    '\u02c6\u2030\u0160\u2039\u0152\u008d\u017d\u008f'
    '\u0090\u2018\u2019\u201c\u201d\u2022\u2013\u2014'
    '\u02dc\u2122\u0161\u203a\u0153\u009d\u017e\u0178';
