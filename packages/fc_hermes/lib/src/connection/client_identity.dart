import 'package:fc_core/fc_core.dart';

/// How this app introduces itself. Always the truth: Hermes shows it to the
/// user and never decides anything by it.
final class HermesClientIdentity {
  const HermesClientIdentity({
    required this.version,
    this.name = 'flutterclaw',
    this.kind = 'mobile',
  });

  final String name;
  final String version;
  final String kind;

  JsonMap toJson() => {'name': name, 'version': version, 'kind': kind};
}
