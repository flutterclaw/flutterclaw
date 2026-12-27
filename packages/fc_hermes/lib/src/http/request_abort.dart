import 'dart:io';

/// Gives up one HTTP request at any moment, also while its connection is still
/// being opened: `dart:io` can only abort a request that it has handed out.
final class RequestAbort {
  HttpClientRequest? _request;
  bool _isFired = false;

  bool get isFired => _isFired;

  /// Puts [request] in reach of [fire]. Throws if that has already happened,
  /// so that nothing is sent for a caller who has left.
  void attach(HttpClientRequest request) {
    // Its error is reported by whatever waits for the response.
    request.done.ignore();
    _request = request;
    if (_isFired) {
      request.abort();
      throw const HttpException('The request was given up');
    }
  }

  /// Has no effect once the response has arrived.
  void fire() {
    if (_isFired) return;
    _isFired = true;
    _request?.abort();
  }
}
