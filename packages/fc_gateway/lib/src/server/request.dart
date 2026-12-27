import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// The other end of a connection.
@immutable
final class Peer {
  const Peer({
    required this.address,
    this.isLoopback = false,
    bool isOnThisPhone = false,
    this._onSignedIn,
  }) : isThisApp = false,
       isOnThisPhone = isLoopback || isOnThisPhone;

  const Peer._thisApp()
    : address = '',
      isLoopback = true,
      isOnThisPhone = false,
      isThisApp = true,
      _onSignedIn = null;

  /// The app's own user interface, connected in memory.
  static const Peer thisApp = Peer._thisApp();

  /// Textual IP address. Empty for the app itself.
  final String address;
  final bool isLoopback;

  /// Whether it is another program on this phone, by whatever address it came.
  final bool isOnThisPhone;
  final bool isThisApp;
  final void Function()? _onSignedIn;

  /// It showed a valid credential, so its connection is not one of a stranger.
  void signedIn() => _onSignedIn?.call();

  @override
  String toString() => isThisApp ? 'this app' : address;
}

/// The body of a request is longer than the route accepts.
final class BodyTooLarge implements Exception {
  const BodyTooLarge(this.limit);

  final int limit;
}

/// The peer stopped sending in the middle of the body.
final class BodyInterrupted implements Exception {
  const BodyInterrupted();
}

/// An HTTP request that passed the checks of its listener, or a call of the app
/// itself.
///
/// Who sent it is not known yet: each protocol has its own way to say so.
final class GatewayRequest {
  GatewayRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.peer,
    required this._body,
    this.contentLength,
  }) : segments = List.unmodifiable(uri.pathSegments);

  factory GatewayRequest.fromCall(HttpCall call, {Peer peer = Peer.thisApp}) {
    return GatewayRequest(
      method: call.method,
      uri: Uri(
        path: call.path,
        queryParameters: call.query.isEmpty ? null : call.query,
      ),
      headers: call.headers,
      peer: peer,
      contentLength: call.body.length,
      body: Stream.value(call.body),
    );
  }

  /// Longest pause inside a body before the peer is given up.
  static const Duration bodyPatience = Duration(seconds: 30);

  /// How long a body of [length] bytes may take in all. A slow phone network
  /// manages this; somebody who only wants to keep the connection does not get
  /// far with a byte now and then.
  static Duration bodyTime(int length) =>
      const Duration(minutes: 1) + Duration(seconds: length ~/ (8 * 1024));

  final String method;

  /// Path and query. The host is not part of it.
  final Uri uri;

  /// Decoded path segments. `/api/sessions/a%2Fb` has three.
  final List<String> segments;

  /// Header names are lowercase; repeated headers are joined with a comma.
  final Map<String, String> headers;
  final Peer peer;

  /// As announced by the peer; null when it did not say.
  final int? contentLength;
  final Stream<List<int>> _body;
  bool _isBodyRead = false;

  /// Whether nothing of the body is left on the wire.
  bool get isBodyRead => _isBodyRead || contentLength == 0;

  String get path => uri.path;

  /// The last value of a repeated parameter wins, as in the reference servers.
  Map<String, String> get query => uri.queryParameters;

  List<String> queryAll(String name) =>
      uri.queryParametersAll[name] ?? const [];

  String? header(String name) => headers[name];

  /// The body as it arrives. Fails with [BodyTooLarge] past [limit] and with
  /// [BodyInterrupted] when the peer goes silent or takes far too long. Single
  /// use.
  Stream<List<int>> openBody({required int limit}) {
    final out = StreamController<List<int>>(sync: true);
    out.onListen = () {
      if ((contentLength ?? 0) > limit) {
        out
          ..addError(BodyTooLarge(limit))
          ..close();
        return;
      }
      var seen = 0;
      // ignore: cancel_subscriptions, see below.
      late final StreamSubscription<List<int>> source;
      late final Timer deadline;
      // A source that ended early is paused, not cancelled: dart:io would drop
      // the connection, and the client would never learn why.
      void fail(Object error) {
        deadline.cancel();
        source.pause();
        out
          ..addError(error)
          ..close();
      }

      deadline = Timer(bodyTime(contentLength ?? limit), () {
        if (!out.isClosed) fail(const BodyInterrupted());
      });
      source = _body
          .timeout(
            bodyPatience,
            onTimeout: (sink) => sink.addError(const BodyInterrupted()),
          )
          .listen(
            (chunk) {
              seen += chunk.length;
              seen > limit ? fail(BodyTooLarge(limit)) : out.add(chunk);
            },
            onError: fail,
            onDone: () {
              deadline.cancel();
              _isBodyRead = true;
              out.close();
            },
          );
      out
        ..onPause = source.pause
        ..onResume = source.resume
        ..onCancel = () {
          deadline.cancel();
          if (!_isBodyRead && !out.isClosed) source.pause();
        };
    };
    return out.stream;
  }

  Future<Uint8List> readBody({int limit = 1 << 20}) async {
    final bytes = BytesBuilder(copy: false);
    await openBody(limit: limit).forEach(bytes.add);
    return bytes.takeBytes();
  }

  /// The body as a JSON object. An empty body reads as an empty object; throws
  /// a [FormatException] for anything else that is not one.
  Future<JsonMap> readJson({int limit = 1 << 20}) async {
    final bytes = await readBody(limit: limit);
    if (bytes.isEmpty) return {};
    return asJsonMap(jsonDecode(utf8.decode(bytes))) ??
        (throw const FormatException('The body must be a JSON object'));
  }
}
