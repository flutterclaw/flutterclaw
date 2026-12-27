import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:flutter/widgets.dart';

/// Lets widgets show a [Live] and be built again when it changes.
extension LiveWatch<T> on Live<T> {
  /// The value. [context] is built again with every new one, for as long as it
  /// asks for it. Only for use while building.
  T watch(BuildContext context) {
    final host = context.getElementForInheritedWidgetOfExactType<LiveHost>()!;
    context.dependOnInheritedElement(host, aspect: this);
    return value;
  }
}

/// Builds with a part of a [Live], and only when that part changes.
class LiveBuilder<T, R> extends StatefulWidget {
  const LiveBuilder({
    required this.live,
    required this.select,
    required this.builder,
    super.key,
  });

  final Live<T> live;
  final R Function(T value) select;
  final Widget Function(BuildContext context, R part) builder;

  @override
  State<LiveBuilder<T, R>> createState() => _LiveBuilderState<T, R>();
}

class _LiveBuilderState<T, R> extends State<LiveBuilder<T, R>> {
  late R _part;
  late StreamSubscription<T> _changes;

  @override
  void initState() {
    super.initState();
    _part = widget.select(widget.live.value);
    _changes = _listen();
  }

  StreamSubscription<T> _listen() => widget.live.changes.listen((value) {
    final next = widget.select(value);
    if (next != _part) setState(() => _part = next);
  });

  @override
  void didUpdateWidget(LiveBuilder<T, R> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.live != widget.live) {
      unawaited(_changes.cancel());
      _changes = _listen();
    }
    _part = widget.select(widget.live.value);
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _part);
}

/// Follows every [Live] that a widget below watches, once. Belongs around the
/// whole app.
class LiveHost extends InheritedWidget {
  const LiveHost({required super.child, super.key});

  @override
  bool updateShouldNotify(LiveHost oldWidget) => false;

  @override
  InheritedElement createElement() => _LiveHostElement(this);
}

class _LiveHostElement extends InheritedElement {
  _LiveHostElement(super.widget);

  final Map<Live<Object?>, _Followed> _all = Map.identity();
  final Set<_Followed> _changed = Set.identity();

  @override
  void updateDependencies(Element dependent, Object? aspect) {
    final live = aspect! as Live<Object?>;
    final watched =
        getDependencies(dependent) as _Watched? ?? _Watched(dependent);
    setDependencies(dependent, watched);
    if (!watched.isBuilding) {
      // The first one in a new build: whatever is not asked for again by the end
      // of it was needed only by the build before.
      watched
        ..isBuilding = true
        ..stale.addAll(watched.lives);
      scheduleMicrotask(() {
        watched.isBuilding = false;
        for (final old in watched.stale) {
          watched.lives.remove(old);
          _leave(old, dependent);
        }
        watched.stale.clear();
      });
    }
    watched.stale.remove(live);
    if (watched.lives.add(live)) {
      (_all[live] ??= _Followed(live, _onChange)).dependents.add(dependent);
    }
  }

  void _onChange(_Followed followed) {
    _changed.add(followed);
    markNeedsBuild();
  }

  /// Dependents may only be told while the tree is being built.
  @override
  Widget build() {
    for (final followed in _changed) {
      for (final dependent in followed.dependents.toList()) {
        dependent.didChangeDependencies();
      }
    }
    _changed.clear();
    return super.build();
  }

  void _leave(Live<Object?> live, Element dependent) {
    final followed = _all[live];
    if (followed == null) return;
    followed.dependents.remove(dependent);
    if (followed.dependents.isEmpty) {
      _changed.remove(followed);
      _all.remove(live)!.close();
    }
  }

  @override
  void removeDependent(Element dependent) {
    if (getDependencies(dependent) case final _Watched watched) {
      for (final live in watched.lives) {
        _leave(live, dependent);
      }
      watched
        ..lives.clear()
        ..stale.clear();
    }
    super.removeDependent(dependent);
  }

  @override
  void unmount() {
    for (final followed in _all.values) {
      followed.close();
    }
    _all.clear();
    super.unmount();
  }
}

/// What one widget watches.
class _Watched {
  _Watched(this.dependent);

  final Element dependent;
  final Set<Live<Object?>> lives = Set.identity();
  final Set<Live<Object?>> stale = Set.identity();
  bool isBuilding = false;
}

/// One subscription for all widgets that watch the same value.
class _Followed {
  _Followed(Live<Object?> live, void Function(_Followed) onChange) {
    _changes = live.changes.listen((_) => onChange(this));
  }

  final Set<Element> dependents = Set.identity();
  late final StreamSubscription<Object?> _changes;

  void close() => unawaited(_changes.cancel());
}
