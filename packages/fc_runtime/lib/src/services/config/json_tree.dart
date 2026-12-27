import 'package:fc_core/fc_core.dart';

/// Applies a merge patch (RFC 7396) to [target] and returns the result: objects
/// are merged, null removes a key, everything else replaces.
JsonMap mergePatch(JsonMap target, JsonMap patch) {
  final result = {...target};
  for (final MapEntry(:key, :value) in patch.entries) {
    if (value == null) {
      result.remove(key);
    } else if (asJsonMap(value) case final inner?) {
      result[key] = mergePatch(asJsonMap(result[key]) ?? const {}, inner);
    } else {
      result[key] = value;
    }
  }
  return result;
}

/// The value at a dotted [path], or null. A key that contains dots itself is
/// found when the rest of the path spells it.
Object? valueAt(JsonMap tree, String path) {
  if (tree.containsKey(path)) return tree[path];
  final dot = path.indexOf('.');
  if (dot < 0) return null;
  final inner = asJsonMap(tree[path.substring(0, dot)]);
  return inner == null ? null : valueAt(inner, path.substring(dot + 1));
}

/// [value] with every object and list made unmodifiable, so that what a
/// service hands out cannot be changed behind its back.
Object? frozen(Object? value) => switch (value) {
  final Map<Object?, Object?> map => Map<String, Object?>.unmodifiable({
    for (final entry in map.entries) '${entry.key}': frozen(entry.value),
  }),
  final List<Object?> list => List<Object?>.unmodifiable(list.map(frozen)),
  _ => value,
};
