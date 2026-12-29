import 'package:fc_daemon/fc_daemon.dart';

import '../api/commands.dart';
import 'node_link.dart';

final class NodeShellCommands implements ShellCommands {
  NodeShellCommands(this._link);

  final NodeLink _link;

  @override
  Stream<List<RunningCommand>> running(String chatId) =>
      _link.watch(_runningIn(chatId));

  static Stream<List<RunningCommand>> Function(LocalNode node) _runningIn(
    String chatId,
  ) => (node) {
    final commands = node.runtime.foreground;
    return mirrored(() => commands.inSession(chatId), [commands.changes]);
  };

  @override
  Future<void> stop(String id) => _link.read(_stopping(id));

  static void Function(LocalNode node) _stopping(String id) =>
      (node) => node.runtime.foreground.stop(id);

  @override
  Future<void> type(String id, String text) => _link.read(_typing(id, text));

  static void Function(LocalNode node) _typing(String id, String text) =>
      (node) => node.runtime.foreground.type(id, text);

  @override
  Future<void> endInput(String id) => _link.read(_ending(id));

  static void Function(LocalNode node) _ending(String id) =>
      (node) => node.runtime.foreground.endInput(id);
}
