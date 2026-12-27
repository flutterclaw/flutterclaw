import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';

/// An adapter in use.
final class OpenAdapter {
  OpenAdapter(this.adapter);

  final ChannelAdapter adapter;

  /// Ends the requests outside of the connection.
  final CancelToken life = CancelToken();
  final Set<Future<Object?>> _requests = {};

  bool get isBusy => _requests.isNotEmpty;

  /// Runs [body] until it is over, [cancel] fires or [life] ends.
  Future<T> request<T>(
    Future<T> Function(ChannelAdapter adapter, CancelToken cancel) body, {
    CancelToken? cancel,
  }) async {
    final own = life.child();
    final unlink = cancel?.onCancel(own.cancel);
    final work = body(adapter, own);
    _requests.add(work);
    try {
      return await work;
    } finally {
      _requests.remove(work);
      unlink?.call();
      own.dispose();
    }
  }

  /// Completes when the requests of now are over, however they end.
  Future<void> get settled => Future.wait([
    for (final request in _requests)
      request.then<void>((_) {}, onError: (_) {}),
  ]);
}

/// Waits for [work], but not longer than [limit]. False when it is not over.
Future<bool> isWithin(Duration limit, Future<void> work) =>
    work.then((_) => true).timeout(limit, onTimeout: () => false);
