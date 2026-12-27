import 'package:fc_core/fc_core.dart';

import '../connection/profile.dart';
import 'invoke_dispatcher.dart';
import 'node_error.dart';
import 'node_operation.dart';

/// Does the work of an operation. Throws [NodeCommandException] to answer with
/// an error.
typedef NodeHandler<P, R> = Future<R> Function(
  P params,
  NodeInvocation invocation,
);

/// The commands this phone offers and the code that carries them out.
///
/// The switches in the app's settings decide what is registered: a command
/// that is not here is neither declared nor answered.
final class NodeHandlers {
  final Map<String, _Registration> _registrations = {};

  /// Offers [operation]. Replaces an earlier handler of the same command.
  void on<P, R>(NodeOperation<P, R> operation, NodeHandler<P, R> handler) {
    _registrations[operation.name] = _Registration(
      operation,
      (invocation) async => operation.encode(
        await handler(operation.decode(invocation.params), invocation),
      ),
    );
  }

  void remove(NodeOperation<Object?, Object?> operation) =>
      _registrations.remove(operation.name);

  bool offers(String command) => _registrations.containsKey(command);

  /// Whether [command] only works while the app is on screen.
  bool needsForeground(String command, NodePlatform platform) =>
      _registrations[command]?.operation.foregroundOn.contains(platform) ??
      false;

  /// Runs the handler. Throws [NodeCommandException] for unknown commands.
  Future<JsonMap?> run(NodeInvocation invocation) {
    final registration = _registrations[invocation.command];
    if (registration == null) {
      throw const NodeCommandException.invalid('unknown command');
    }
    return registration.run(invocation);
  }

  /// What to tell the gateway: the registered commands, the capabilities they
  /// belong to and [permissions].
  NodeProfile profile(
    NodePlatform platform, {
    Map<String, bool> permissions = const {},
    List<String> extraCaps = const [],
  }) {
    final operations = [for (final r in _registrations.values) r.operation];
    final caps = {
      for (final operation in operations)
        // The iOS app shows notifications without declaring a capability.
        if (platform == NodePlatform.android ||
            operation.name != 'system.notify')
          operation.cap,
      ...extraCaps,
    };
    // Sorted, so that the order of registration does not look like a change
    // that somebody has to approve.
    return NodeProfile(
      caps: caps.toList()..sort(),
      commands: [for (final o in operations) o.name]..sort(),
      permissions: permissions,
    );
  }
}

final class _Registration {
  const _Registration(this.operation, this.run);

  final NodeOperation<Object?, Object?> operation;
  final Future<JsonMap?> Function(NodeInvocation invocation) run;
}
