import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show McpServer, ToolDescriptor;

export 'package:fc_runtime/fc_runtime.dart'
    show
        McpConnectionState,
        McpPaste,
        McpPasteProblem,
        McpProgram,
        McpProgramKind,
        McpServer,
        McpStep,
        McpWish,
        isHeader,
        isVariableName,
        ShellExecutor,
        ToolDescriptor;

/// Services on the internet, at home or on this phone itself, whose tools the
/// agents of this phone can use: MCP servers.
abstract interface class Services {
  Live<List<McpServer>> get all;

  /// What the service [name] offers, whoever may use it, as it said last. Empty
  /// until it was reached once.
  Future<List<ToolDescriptor>> toolsOf(String name);

  /// Adds a service or changes the choices about one, and connects to it.
  /// Without a [credential] the stored one stays, unless the address is another
  /// one.
  /// [headers] are values for headers it wants besides; an empty one is removed.
  Future<McpServer> save(
    McpServer service, {
    String? credential,
    Map<String, String> headers = const {},
  });

  /// Adds or changes a service that is a program, and allows it to run: only for
  /// a page that has just shown what will run. [values] are those of its
  /// variables; one that is not in it stays, and an empty one is removed.
  /// Follow [all] to see it start.
  Future<McpServer> saveProgram(
    McpServer service, {
    Map<String, String> values = const {},
  });

  /// The end of what the program of [name] wrote to its log.
  Future<String> outputOf(String name);

  /// Deletes the stored credential and connects without it.
  Future<McpServer> removeCredential(String name);

  Future<void> remove(String name);
  Future<McpServer> reconnect(String name);
}
