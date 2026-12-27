import 'package:fc_core/fc_core.dart';

/// Phone systems a node can run on.
enum NodePlatform { android, ios }

/// A command of the node protocol with its parameters [P] and result [R].
final class NodeOperation<P, R> {
  const NodeOperation(
    this.name, {
    required this.cap,
    required this.platforms,
    required this._decode,
    required this._encode,
    this.foregroundOn = const {},
    this.needsAllowlist = false,
  });

  /// Such as `camera.snap`.
  final String name;

  /// The capability that covers the command.
  final String cap;

  /// Systems whose official app has the command. The gateway lets agents use
  /// it elsewhere only if its owner allows it.
  final Set<NodePlatform> platforms;

  /// Systems on which the app must be in the foreground.
  final Set<NodePlatform> foregroundOn;

  /// Whether the gateway refuses the command until its owner adds it to
  /// `gateway.nodes.commands.allow`.
  final bool needsAllowlist;

  final P Function(JsonMap params) _decode;
  final JsonMap? Function(R result) _encode;

  /// Reads parameters. Values out of range are moved into it; only missing or
  /// contradictory ones throw `NodeCommandException` with `INVALID_REQUEST`.
  P decode(JsonMap params) => _decode(params);

  /// The result as sent, without null members; null for commands that return
  /// nothing.
  JsonMap? encode(R result) => _encode(result);
}

/// Parameters of commands that take none.
final class NoParams {
  const NoParams();

  static NoParams fromJson(JsonMap _) => const NoParams();
}

/// Reads the integer at [key] and moves it between [min] and [max].
int clampedInt(
  JsonMap json,
  String key, {
  required int orElse,
  required int min,
  required int max,
}) => (json.number(key)?.round() ?? orElse).clamp(min, max);

/// Reads the ISO 8601 time at [key] as UTC. A time without zone counts as the
/// phone's local time.
DateTime? isoTime(JsonMap json, String key) =>
    DateTime.tryParse(json.str(key) ?? '')?.toUtc();

/// [time] in the form the protocol uses.
String? isoText(DateTime? time) => time?.toUtc().toIso8601String();
