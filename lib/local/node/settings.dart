import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/settings.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

/// The configuration of the agents.
final class NodeSettings implements PhoneSettings {
  NodeSettings(this._link);

  final NodeLink _link;

  late final Mirror<ConfigSnapshot> _all = Mirror(
    const ConfigSnapshot(values: {}, hash: ''),
    _snapshotOf,
  );

  /// With the default of everything that nobody has set.
  late final Mirror<JsonMap> _effective = Mirror(const {}, _effectiveOf);

  /// The complete values come first, for those who read them when [all] tells of
  /// a change.
  List<Mirror<Object?>> get mirrors => [_effective, _all];

  static Stream<ConfigSnapshot> _snapshotOf(LocalNode node) =>
      mirrored(() => node.runtime.config.snapshot, [
        catalogChanges(node, const {Catalog.config}),
      ]);

  static Stream<JsonMap> _effectiveOf(LocalNode node) {
    final config = node.runtime.config;
    return mirrored(
      () => {
        for (final section in {
          ...config.defaults.keys,
          ...config.snapshot.values.keys,
        })
          section: config.value(section),
      },
      [
        catalogChanges(node, const {Catalog.config}),
      ],
    );
  }

  @override
  Live<ConfigSnapshot> get all => _all.live;

  @override
  Object? operator [](String path) => _at(_effective.live.value, path);

  @override
  Future<void> set(String path, Object? value) =>
      _link.change((node) => _set(node.runtime.config, path, value));

  @override
  Future<JsonMap> schema() => _link.read(_schemaOf);

  static JsonMap _schemaOf(LocalNode node) => node.runtime.config.schema;

  static Future<void> _set(
    ConfigService config,
    String path,
    Object? value,
  ) async {
    var patch = _replacing(_at(config.snapshot.values, path), value);
    for (final key in path.split('.').reversed) {
      patch = {key: patch};
    }
    await config.patch(patch! as JsonMap);
  }

  /// A patch merges objects, so what the new value does not have any more is
  /// taken out by name.
  static Object? _replacing(Object? before, Object? value) {
    final after = asJsonMap(value);
    if (after == null) return value;
    final old = asJsonMap(before) ?? const {};
    return <String, Object?>{
      for (final key in old.keys)
        if (!after.containsKey(key)) key: null,
      for (final MapEntry(:key, :value) in after.entries)
        key: _replacing(old[key], value),
    };
  }

  /// The value at a dotted path, where a key can have dots as well.
  static Object? _at(JsonMap tree, String path) {
    if (tree.containsKey(path)) return tree[path];
    for (
      var dot = path.indexOf('.');
      dot >= 0;
      dot = path.indexOf('.', dot + 1)
    ) {
      final inner = asJsonMap(tree[path.substring(0, dot)]);
      if (inner == null) continue;
      if (_at(inner, path.substring(dot + 1)) case final found?) return found;
    }
    return null;
  }
}
