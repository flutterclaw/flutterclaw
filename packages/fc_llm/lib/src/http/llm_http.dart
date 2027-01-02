import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../model/error.dart';
import 'transport_failure.dart';

/// A request ready to be sent, credentials included.
@immutable
final class WireRequest {
  const WireRequest(
    this.method,
    this.uri, {
    this.headers = const {},
    this.body,
    this.secrets = const [],
  });

  WireRequest.postJson(
    this.uri,
    JsonMap json, {
    Map<String, String> headers = const {},
    this.secrets = const [],
  }) : method = 'POST',
       headers = {'content-type': 'application/json', ...headers},
       body = utf8.encode(encodeJson(json));

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List? body;

  /// Values that must never show up in an error message.
  final List<String> secrets;

  WireRequest withHeaders(Map<String, String> extra, {List<String>? secrets}) =>
      WireRequest(
        method,
        uri,
        headers: {...headers, ...extra},
        body: body,
        secrets: secrets ?? this.secrets,
      );
}

/// The start of an answer; the body follows as a stream.
final class WireResponse {
  WireResponse(this.status, this.headers, this.body);

  final int status;

  /// Names in lower case.
  final Map<String, String> headers;

  /// Must be listened to, or the connection stays open.
  final Stream<List<int>> body;

  bool get isSuccess => status >= 200 && status < 300;

  String get contentType =>
      (headers['content-type'] ?? '').split(';').first.trim().toLowerCase();

  /// The body as text, cut after [maxBytes].
  ///
  /// All of it has to arrive within [limit]. Throws an [LlmException] if it
  /// does not, or if the connection fails. The body of a refusal is returned
  /// as far as it came, because the status says what matters.
  Future<String> readText({
    int maxBytes = 256 * 1024,
    Duration limit = const Duration(seconds: 10),
  }) async {
    final bytes = BytesBuilder(copy: false);
    final done = Completer<void>();
    void finish([LlmException? error]) {
      if (done.isCompleted) return;
      error == null ? done.complete() : done.completeError(error);
    }

    final subscription = body.listen(
      (chunk) {
        bytes.add(chunk);
        if (bytes.length >= maxBytes) finish();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
      onDone: finish,
      cancelOnError: true,
    );
    final timer = Timer(
      limit,
      () => finish(
        const LlmException(LlmFailure.timeout, 'The answer took too long.'),
      ),
    );
    try {
      await done.future;
    } on LlmException catch (error) {
      if (isSuccess || error.isCancelled) rethrow;
    } finally {
      timer.cancel();
      subscription.cancel().ignore();
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }
}

/// Sends requests through one shared client.
///
/// Redirects are never followed: a request carries a credential that belongs
/// to one host, and the client would resend its headers to the next one.
final class LlmHttp {
  LlmHttp(this._client);

  final http.Client _client;
  final Set<void Function()> _lingering = {};

  /// Sends [request] and completes when the response headers are there.
  ///
  /// Cancelling [cancel] closes the connection, now or while the body is being
  /// read. Throws an [LlmException]. Without a [timeout] only connecting has a
  /// limit, which is that of the client.
  Future<WireResponse> send(
    WireRequest request, {
    required CancelToken cancel,
    Duration? timeout,
  }) async {
    if (cancel.isCancelled) throw _cancelled(cancel.reason);
    final abort = Completer<void>();
    void close() {
      if (!abort.isCompleted) abort.complete();
    }

    final stopWatching = cancel.onCancel((_) => close());
    final outgoing =
        http.AbortableRequest(
            request.method,
            request.uri,
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers.addAll(request.headers);
    final body = request.body;
    if (body != null) outgoing.bodyBytes = body;

    final sending = _client.send(outgoing);
    try {
      final response = await cancel.race(
        timeout == null ? sending : sending.timeout(timeout),
      );
      return WireResponse(response.statusCode, {
        for (final header in response.headers.entries)
          header.key.toLowerCase(): header.value,
      }, _body(response.stream, request, cancel, close, stopWatching));
    } on Object catch (error) {
      stopWatching();
      close();
      // A client that ignores the abort may still deliver a response.
      sending.then((late) => late.stream.listen(null).cancel()).ignore();
      if (error is CancelledException) throw _cancelled(error.reason);
      throw transportFailure(
        error,
        host: request.uri.host,
        secrets: request.secrets,
      );
    }
  }

  Stream<List<int>> _body(
    Stream<List<int>> source,
    WireRequest request,
    CancelToken cancel,
    void Function() close,
    void Function() stopWatching,
  ) {
    late final StreamSubscription<List<int>> subscription;
    late final StreamController<List<int>> out;
    void Function()? stopCancelling;
    void finish() {
      stopWatching();
      stopCancelling?.call();
    }

    out = StreamController(
      onListen: () {
        subscription = source.listen(
          out.add,
          onError: (Object error) {
            finish();
            if (out.isClosed) return;
            out.addError(
              cancel.isCancelled
                  ? _cancelled(cancel.reason)
                  : transportFailure(
                      error,
                      host: request.uri.host,
                      secrets: request.secrets,
                    ),
            );
            out.close();
          },
          onDone: () {
            finish();
            if (!out.isClosed) out.close();
          },
          cancelOnError: true,
        );
        // Not every client reports an abort through the body.
        stopCancelling = cancel.onCancel((reason) {
          if (out.isClosed) return;
          out.addError(_cancelled(reason));
          out.close();
          subscription.cancel().ignore();
        });
      },
      onPause: () => subscription.pause(),
      onResume: () => subscription.resume(),
      onCancel: () {
        finish();
        close();
        return subscription.cancel();
      },
    );
    return out.stream;
  }

  /// Reads the rest of a stream whose content is complete, so the connection
  /// can be used again. Cancels [connection] when that takes longer than
  /// [limit].
  void drain<T>(
    StreamIterator<T> rest,
    CancelToken connection, {
    required Duration limit,
  }) {
    late final Timer timer;
    void stop() {
      if (!_lingering.remove(stop)) return;
      timer.cancel();
      connection.cancel();
      rest.cancel().ignore();
    }

    _lingering.add(stop);
    timer = Timer(limit, stop);
    Future<void> read() async {
      while (_lingering.contains(stop) && await rest.moveNext()) {}
      stop();
    }

    // The answer was already delivered; how the connection ends is irrelevant.
    read().catchError((Object _) => stop()).ignore();
  }

  /// Closes connections that only wait to be reused. The client itself belongs
  /// to the caller.
  void close() {
    for (final stop in List.of(_lingering)) {
      stop();
    }
  }
}

LlmException _cancelled(String? reason) => LlmException(
  LlmFailure.cancelled,
  reason == null ? 'Cancelled.' : 'Cancelled: $reason',
);
