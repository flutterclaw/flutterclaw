import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../wire/values/prompt_card.dart';

/// How a [ServerRequest] ended.
enum ServerRequestOutcome {
  /// Answered here.
  answered,

  /// Refused here.
  declined,

  /// Another client answered, the turn ended, or it expired.
  withdrawn,
}

/// A question the server asks this client and waits for.
///
/// It survives a lost connection: the server repeats what is still open, and
/// an answer given in between is delivered then. It is answered at most once.
final class ServerRequest {
  ServerRequest._(this.id, this.method, this.params, this.sessionId)
    : prompt = _decodePrompt(id, method, params, sessionId);

  /// Unique on the server.
  final String id;

  /// `approval`, `clarify`, `sudo`, `secret`, …
  final String method;
  final JsonMap params;
  final String sessionId;

  /// The question, for the two methods with a card of their own.
  final HermesPrompt? prompt;
  final Completer<ServerRequestOutcome> _settled = Completer();
  _Delivery? _delivery;
  JsonMap? _result;
  RpcError? _error;

  /// The current connection has carried the answer. A list of open requests
  /// that still names this one is older than the answer.
  bool _isDelivered = false;

  bool get isOpen => !_settled.isCompleted;

  bool get _hasAnswer => _result != null || _error != null;

  /// Completes when the request no longer needs an answer: close its card.
  Future<ServerRequestOutcome> get settled => _settled.future;

  /// Answers with [result]. Does nothing if the request is settled.
  void answer(JsonMap result) {
    if (!isOpen) return;
    _result = result;
    _settled.complete(ServerRequestOutcome.answered);
    _deliver();
  }

  /// Answers a request for one text, such as a password. An empty text means
  /// that the user cancelled.
  void answerValue(String value) => answer({'value': value});

  void refuse(RpcError error) {
    if (!isOpen) return;
    _error = error;
    _settled.complete(ServerRequestOutcome.declined);
    _deliver();
  }

  void _withdraw() {
    if (isOpen) _settled.complete(ServerRequestOutcome.withdrawn);
  }

  /// Sends the answer if there is one and somebody to take it. Sending again
  /// on the next connection is right: the server repeats what it did not get.
  void _deliver() {
    final delivery = _delivery;
    if (delivery == null || !_hasAnswer) return;
    _delivery = null;
    _isDelivered = true;
    if (_result case final result?) {
      delivery.respond(result);
      // Passwords must not stay in memory for the sake of a repetition. If
      // one is repeated all the same, the user is asked again.
      if (prompt == null) _result = null;
    } else if (_error case final error?) {
      delivery.refuse(error);
    }
  }

  /// A shape we cannot read becomes a request without a prompt, which the UI
  /// can still refuse.
  static HermesPrompt? _decodePrompt(
    String id,
    String method,
    JsonMap params,
    String sessionId,
  ) {
    try {
      return switch (method) {
        'approval' => ApprovalPrompt.fromJson(
          params,
          sessionId: sessionId,
          requestId: id,
        ),
        'clarify' => ClarifyPrompt.fromJson(
          params,
          sessionId: sessionId,
          requestId: id,
        ),
        _ => null,
      };
    } on JsonShapeError {
      return null;
    }
  }
}

/// The way back to the server for one delivery of a request.
final class _Delivery {
  _Delivery(this.respond, this.refuse);

  final void Function(JsonMap result) respond;
  final void Function(RpcError error) refuse;
}

/// Keeps the requests of a server across connections.
final class ServerRequestDesk {
  ServerRequestDesk({required this.handledMethods});

  /// Every other method is refused as unknown, so the server falls back at
  /// once instead of waiting for a card that nobody shows.
  final Set<String> handledMethods;

  /// Answers are kept in case the server did not get them, but not for ever.
  static const int _maxRemembered = 64;
  static const int _maxWithdrawn = 256;

  final Map<String, ServerRequest> _requests = {};

  /// Ids the server has given up. A list of open requests made just before can
  /// arrive after that and must not bring them back.
  final Set<String> _withdrawn = {};
  final StreamController<ServerRequest> _added = StreamController.broadcast();

  /// New requests. A repeat of a known one is not announced again.
  Stream<ServerRequest> get added => _added.stream;

  /// Requests that wait for an answer, oldest first.
  List<ServerRequest> get open => [
    for (final request in _requests.values)
      if (request.isOpen) request,
  ];

  ServerRequest? find(String id) => _requests[id];

  bool isWithdrawn(String id) => _withdrawn.contains(id);

  /// Takes a request or its repetition: on a new connection, or in one of the
  /// lists of open requests, which overlap. Returns false if the method is not
  /// handled here, and calls [onAdded] if the request is new.
  bool receive({
    required String id,
    required String method,
    required JsonMap params,
    required String sessionId,
    required void Function(JsonMap result) respond,
    required void Function(RpcError error) refuse,
    required void Function() onAdded,
  }) {
    if (!handledMethods.contains(method)) return false;
    var known = _requests[id];
    if (isWithdrawn(id) || (known?._isDelivered ?? false)) return true;
    if (known != null && !known.isOpen && !known._hasAnswer) known = null;
    final request = known ?? ServerRequest._(id, method, params, sessionId);
    request._delivery = _Delivery(respond, refuse);
    if (known == null) {
      _dropOldAnswers();
      _requests[id] = request;
      _added.add(request);
      onAdded();
    } else {
      request._deliver();
    }
    return true;
  }

  /// The server no longer waits for request [id]; nothing may be sent.
  void withdraw(String id) {
    _withdrawn.add(id);
    if (_withdrawn.length > _maxWithdrawn) _withdrawn.remove(_withdrawn.first);
    final request = _requests.remove(id);
    if (request == null) return;
    request._delivery = null;
    request._withdraw();
  }

  void _dropOldAnswers() {
    if (_requests.length < _maxRemembered) return;
    _requests.removeWhere((_, request) => !request.isOpen);
  }

  /// The connection is gone. Everything stays until the next one tells what is
  /// still open.
  void connectionLost() {
    for (final request in _requests.values) {
      request
        .._delivery = null
        .._isDelivered = false;
    }
  }

  /// All open requests have been repeated: withdraws the ones that were not.
  void forgetUndelivered() {
    _requests.removeWhere((_, request) {
      if (request._delivery != null || request._isDelivered) return false;
      request._withdraw();
      return true;
    });
  }

  Future<void> close() async {
    for (final request in _requests.values) {
      request._withdraw();
    }
    _requests.clear();
    await _added.close();
  }
}
