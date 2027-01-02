import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart'
    show McpServer, ServiceSignIn, ToolDescriptor;

export 'package:fc_runtime/fc_runtime.dart'
    show
        McpConnectionState,
        McpPaste,
        McpPasteProblem,
        McpProgram,
        McpProgramKind,
        McpServer,
        McpSignIn,
        McpStep,
        McpWish,
        Connector,
        ConnectorKind,
        ConnectorLogin,
        ServiceSignIn,
        SignInProblem,
        connectors,
        isHeader,
        isVariableName,
        ShellExecutor,
        ToolDescriptor;

/// Where a sign-in at a service stands.
sealed class ServiceStep {
  const ServiceStep();
}

/// The page of the service is open, or the user opens it with the code of
/// [signIn].
final class ServiceInBrowser extends ServiceStep {
  const ServiceInBrowser(this.signIn);

  final ServiceSignIn signIn;
}

/// It is there, with its tools if it answers.
final class ServiceSignedIn extends ServiceStep {
  const ServiceSignedIn(this.service);

  final McpServer service;
}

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

  /// Signs in at [service] in the browser, which opens by itself and closes when
  /// it is done. [service] is added then, and changed in nothing before that.
  ///
  /// Whoever stops listening gives up. The trouble of one that did not work has
  /// the name of a [SignInProblem] as its reason.
  Stream<ServiceStep> signIn(McpServer service);

  /// Shows the page of a sign-in that is under way.
  Future<void> openPage(ServiceSignIn signIn);

  /// For a browser that did not come back to this phone: [address] is where it
  /// ended.
  Future<void> endedAt(String signInId, Uri address);

  /// The sign-in that an agent has started with the consent of the user, and that
  /// waits for them. Null when there is none.
  Live<ServiceSignIn?> get asked;

  /// Gives up [asked].
  Future<void> cancelSignIn(String signInId);

  /// Deletes the stored credential or signs out, and connects without it.
  Future<McpServer> removeCredential(String name);

  Future<void> remove(String name);
  Future<McpServer> reconnect(String name);
}
