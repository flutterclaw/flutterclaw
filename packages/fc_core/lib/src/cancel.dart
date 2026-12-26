import 'dart:async';

/// Thrown by code that stopped because its [CancelToken] was cancelled.
final class CancelledException implements Exception {
  const CancelledException([this.reason]);

  /// Why the work was cancelled, for logs and for tool results. Not shown to
  /// the user as is.
  final String? reason;

  @override
  String toString() => reason == null ? 'Cancelled' : 'Cancelled: $reason';
}

/// A one-shot, thread-of-control-friendly cancellation signal.
///
/// Tokens form a tree: cancelling a parent cancels every child, never the
/// other way round. Long-lived tokens do not leak their children because a
/// child detaches itself once [dispose]d.
final class CancelToken {
  CancelToken() : _parent = null;

  CancelToken._child(this._parent) {
    final parent = _parent!;
    if (parent.isCancelled) {
      cancel(parent.reason);
    } else {
      parent._children.add(this);
    }
  }

  /// A token that can never be cancelled.
  static final CancelToken never = _NeverToken();

  final CancelToken? _parent;
  final Set<CancelToken> _children = {};
  final List<void Function(String? reason)> _listeners = [];
  Completer<void>? _completer;
  bool _cancelled = false;
  String? _reason;

  bool get isCancelled => _cancelled;

  /// The reason passed to [cancel], if any.
  String? get reason => _reason;

  /// Completes when the token is cancelled. Never completes with an error.
  Future<void> get whenCancelled {
    if (_cancelled) return Future.value();
    return (_completer ??= Completer<void>()).future;
  }

  /// Cancels this token and its children. Later calls do nothing, so the first
  /// reason wins.
  void cancel([String? reason]) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    _completer?.complete();
    final listeners = List.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener(reason);
    }
    final children = List.of(_children);
    _children.clear();
    for (final child in children) {
      child.cancel(reason);
    }
    _parent?._children.remove(this);
  }

  /// Runs [listener] once, synchronously, when the token is cancelled; at once
  /// if it already is. Returns a function that removes the listener.
  void Function() onCancel(void Function(String? reason) listener) {
    if (_cancelled) {
      listener(_reason);
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Throws [CancelledException] if the token is cancelled.
  void throwIfCancelled() {
    if (_cancelled) throw CancelledException(_reason);
  }

  /// A token cancelled together with this one, and independently of it.
  CancelToken child() => CancelToken._child(this);

  /// Detaches a child from its parent. Call it when the work the child guards
  /// has finished and the parent lives on.
  void dispose() {
    _parent?._children.remove(this);
    _listeners.clear();
  }

  /// Completes with [work], or with [CancelledException] if the token is
  /// cancelled first. The work itself is not interrupted: pass the token to it
  /// as well.
  Future<T> race<T>(Future<T> work) {
    if (_cancelled) {
      work.ignore();
      return Future.error(CancelledException(_reason));
    }
    final result = Completer<T>();
    final remove = onCancel((reason) {
      if (!result.isCompleted) {
        result.completeError(CancelledException(reason));
      }
    });
    work.then(
      (value) {
        remove();
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        remove();
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future;
  }

  /// Waits for [duration] or until the token is cancelled, then throws in the
  /// latter case.
  Future<void> delay(Duration duration) async {
    throwIfCancelled();
    final done = Completer<void>();
    final timer = Timer(duration, () {
      if (!done.isCompleted) done.complete();
    });
    final remove = onCancel((reason) {
      if (!done.isCompleted) done.completeError(CancelledException(reason));
    });
    try {
      await done.future;
    } finally {
      timer.cancel();
      remove();
    }
  }
}

final class _NeverToken extends CancelToken {
  @override
  void cancel([String? reason]) {
    throw UnsupportedError('CancelToken.never cannot be cancelled');
  }

  @override
  void Function() onCancel(void Function(String? reason) listener) => () {};

  @override
  CancelToken child() => CancelToken();
}
