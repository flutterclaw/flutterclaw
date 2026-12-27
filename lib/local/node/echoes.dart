import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A result, with the numbers of the events that the call itself caused.
final class Noted<R> {
  const Noted(this.result, this.causes);

  final R result;
  final Set<int> causes;
}

/// Tells which agents changed their documents or skills, without repeating what
/// was just changed from here: an editor would take it for the work of somebody
/// else.
final class Echoes {
  final StreamController<String> _changed = StreamController.broadcast();

  /// What arrived while calls are under way, by the number of the event.
  final Map<int, String> _held = {};
  final Set<int> _own = {};
  int _calls = 0;
  StreamSubscription<(int, String)>? _events;

  /// Ids of agents.
  Stream<String> get changed => _changed.stream;

  Future<void> follow(NodeIsolate node) async {
    await stop();
    _events = node
        .watch(_changesOf)
        .listen(
          (event) =>
              _calls == 0 ? _changed.add(event.$2) : _held[event.$1] = event.$2,
          // The agent ended, which `ThisPhone.state` tells.
          onError: (Object _) {},
        );
  }

  Future<void> stop() async {
    final events = _events;
    _events = null;
    await events?.cancel();
  }

  void close() {
    unawaited(stop());
    unawaited(_changed.close());
  }

  /// Waits for a [call] made of [noted] and keeps quiet about what it caused.
  Future<R> hush<R>(Future<Noted<R>> call) async {
    _calls++;
    try {
      final noted = await call;
      _own.addAll(noted.causes);
      return noted.result;
    } finally {
      if (--_calls == 0) {
        for (final MapEntry(key: number, value: agentId) in _held.entries) {
          if (!_own.contains(number) && !_changed.isClosed) {
            _changed.add(agentId);
          }
        }
        _held.clear();
        _own.clear();
      }
    }
  }

  static Stream<(int, String)> _changesOf(LocalNode node) =>
      _on(node.runtime).map((event) => (event.cursor, event.agentId));

  static Stream<CatalogChanged> _on(ClawRuntime runtime) => runtime.events
      .where(
        (event) =>
            event is CatalogChanged &&
            const {
              Catalog.agents,
              Catalog.memory,
              Catalog.skills,
            }.contains(event.catalog),
      )
      .cast<CatalogChanged>();

  /// [change] with a note of what it caused. Events come while the code runs, so
  /// what is announced before [change] first waits is certainly its own work.
  static Future<Noted<R>> Function(LocalNode node) noted<R>(
    Future<R> Function(ClawRuntime runtime) change,
  ) => (node) async {
    final causes = <int>{};
    final events = _on(node.runtime).listen((e) => causes.add(e.cursor));
    final result = change(node.runtime);
    unawaited(events.cancel());
    return Noted(await result, causes);
  };
}
