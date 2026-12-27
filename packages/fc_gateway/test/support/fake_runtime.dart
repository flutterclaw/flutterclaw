import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';

/// As much of a runtime as the gateway itself needs: settings, events and the
/// phone. The protocols are tested with the real one.
final class FakeRuntime implements ClawRuntime {
  FakeRuntime({JsonMap gateway = const {}}) {
    config.values.addAll(gateway);
  }

  final StreamController<RuntimeEvent> _events = StreamController.broadcast(
    sync: true,
  );

  @override
  final FakeHost host = FakeHost();

  @override
  late final EnergyService energy = LocalEnergy(host);

  @override
  late final FakeConfig config = FakeConfig(
    onChange: () => _events.add(
      CatalogChanged(
        cursor: 0,
        at: DateTime.now(),
        agentId: 'default',
        catalog: Catalog.config,
      ),
    ),
  );

  @override
  Stream<RuntimeEvent> get events => _events.stream;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class FakeConfig implements ConfigService {
  FakeConfig({required this.onChange});

  final void Function() onChange;

  /// Settings below `gateway`.
  final Map<String, Object?> values = {};

  /// Changes a setting, as the settings screen does.
  void set(String name, Object? value) {
    values[name] = value;
    onChange();
  }

  @override
  Object? value(String path) => values[path.replaceFirst('gateway.', '')];

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
