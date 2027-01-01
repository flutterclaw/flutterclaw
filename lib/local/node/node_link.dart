import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'trouble_of.dart';

final Logger _log = Logger('app.phone');

/// How the parts of the administration reach the agent, which can end and start
/// again under them.
///
/// The functions run in the isolate of the agent. They bring along every
/// variable around them, so write each call as a short method that uses nothing
/// but its parameters.
final class NodeLink {
  NodeLink({
    required Future<NodeIsolate> Function() node,
    required bool Function() isOnline,
  }) : this._(node, isOnline);

  NodeLink._(this._node, this._isOnline);

  /// Waits while the agent starts, and fails when it does not run.
  final Future<NodeIsolate> Function() _node;
  final bool Function() _isOnline;

  Object _explained(Object error) => troubleOf(error, isOnline: _isOnline());

  /// Runs [task] next to the agent. Whatever it throws becomes a `Trouble`.
  Future<R> read<R>(FutureOr<R> Function(LocalNode node) task) async {
    try {
      final node = await _node();
      return await node.run(task);
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(_explained(error), stack);
    }
  }

  /// Like [read], for what changes something: every [Mirror] shows the change
  /// when this completes.
  Future<R> change<R>(FutureOr<R> Function(LocalNode node) task) =>
      read(_announced(task));

  /// Follows a stream made next to the agent. It fails when the agent ends.
  Stream<R> watch<R>(Stream<R> Function(LocalNode node) source) async* {
    final NodeIsolate node;
    try {
      node = await _node();
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(_explained(error), stack);
    }
    yield* node
        .watch(source)
        .handleError(
          (Object error, StackTrace stack) =>
              Error.throwWithStackTrace(_explained(error), stack),
        );
  }

  /// Messages between isolates keep their order. A turn of the event loop lets
  /// everything that follows from a change be sent before its result is.
  static Future<R> Function(LocalNode node) _announced<R>(
    FutureOr<R> Function(LocalNode node) task,
  ) => (node) async {
    try {
      return await task(node);
    } finally {
      await Future<void>.delayed(Duration.zero);
    }
  };
}

/// A copy of something in the isolate of the agent that follows its changes.
///
/// It keeps the last value while the agent does not run.
final class Mirror<T> {
  /// [source] is one made with [mirrored].
  Mirror(this._empty, this._source, {this.isWorthTelling})
    : live = LiveValue(_empty);

  final T _empty;
  final Stream<T> Function(LocalNode node) _source;

  /// Whether a new value differs from the one before, for sources that emit
  /// more often than something changes. Null passes on everything.
  final bool Function(T before, T after)? isWorthTelling;
  final LiveValue<T> live;
  StreamSubscription<T>? _subscription;

  /// Follows [node] from now on. Completes with the first value.
  Future<void> follow(NodeIsolate node) async {
    await stop();
    final first = Completer<void>();
    _subscription = node
        .watch(_source)
        .listen(
          (value) {
            if (isWorthTelling?.call(live.value, value) ?? true) {
              live.value = value;
            }
            if (!first.isCompleted) first.complete();
          },
          onError: (Object error, StackTrace stack) {
            if (!first.isCompleted) {
              first.completeError(error, stack);
            } else if (error is! RemoteGone) {
              _log.warning('A list was not read: ${error.runtimeType}');
            }
          },
          onDone: () {
            if (!first.isCompleted) first.completeError(const RemoteGone());
          },
        );
    await first.future;
  }

  Future<void> stop() async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }

  /// For what exists only while the agent runs, when it does not come back.
  void forget() => live.value = _empty;

  void close() {
    unawaited(stop());
    live.close();
  }
}

/// What [read] gives now, and again after events of [changes]. Runs next to the
/// agent.
///
/// Several events in a row cause one reading, which happens before the event
/// loop goes on.
Stream<R> mirrored<R>(R Function() read, List<Stream<Object?>> changes) {
  final subscriptions = <StreamSubscription<Object?>>[];
  late final StreamController<R> values;
  var isWaiting = false;

  void tell() {
    isWaiting = false;
    if (!values.hasListener || values.isClosed) return;
    try {
      values.add(read());
    } on Object catch (error, stack) {
      values.addError(error, stack);
    }
  }

  void onChange(Object? _) {
    if (isWaiting) return;
    isWaiting = true;
    scheduleMicrotask(tell);
  }

  values = StreamController(
    sync: true,
    onListen: () {
      for (final stream in changes) {
        subscriptions.add(stream.listen(onChange));
      }
      tell();
    },
    onCancel: () =>
        [for (final subscription in subscriptions) subscription.cancel()].wait,
  );
  return values.stream;
}

/// Announcements that one of [catalogs] changed.
Stream<Object?> catalogChanges(LocalNode node, Set<Catalog> catalogs) =>
    node.runtime.events.where(
      (event) => event is CatalogChanged && catalogs.contains(event.catalog),
    );

/// [steps], with [end] once they are over or nobody listens any more.
Stream<T> withEnd<T>(Stream<T> steps, Future<void> Function() end) {
  StreamSubscription<T>? subscription;
  late final StreamController<T> passed;
  return (passed = StreamController(
    onListen: () => subscription = steps.listen(
      passed.add,
      onError: passed.addError,
      onDone: () => unawaited(passed.close()),
    ),
    onPause: () => subscription?.pause(),
    onResume: () => subscription?.resume(),
    onCancel: () async {
      await subscription?.cancel();
      await end();
    },
  )).stream;
}
