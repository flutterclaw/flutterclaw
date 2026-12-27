/// The server is too old for this function.
final class HermesUnsupported implements Exception {
  const HermesUnsupported(this.feature);

  final String feature;

  @override
  String toString() => 'This server does not support $feature';
}
