import 'package:meta/meta.dart';

/// How a server is doing.
enum McpConnectionState {
  off,
  connecting,

  /// It answered last time. A program need not run now: it starts when one of
  /// its tools is used.
  ready,
  needsLogin,

  /// It is a program, and the owner has not said on this phone that it may run
  /// as it stands in the configuration.
  needsConsent,

  /// It is a program, and there is no Linux here to run it in.
  needsLinux,
  failed,
}

/// How the sign-in at a service is doing that the user did in a browser.
enum McpSignIn {
  /// There is none. The server needs no login, or has a key.
  none,
  active,

  /// The service does not accept it any more, so the user has to sign in again.
  ended,
}

/// What a server that is a program does before it can answer.
enum McpStep {
  /// What its command needs is being installed in Linux.
  installing,

  /// It was started. The first time, launchers such as `npx` download the
  /// program itself.
  starting,
}

/// A server that is started by a command in the Linux of the phone, and speaks
/// over its input and output.
@immutable
final class McpProgram {
  const McpProgram({
    required this.command,
    this.arguments = const [],
    this.variables = const {},
    this.missing = const {},
    this.workspaceOf,
  });

  /// A program, such as `npx`. Not a line for a shell.
  final String command;

  /// Each `${NAME}` with one of the [variables] stands for its value.
  final List<String> arguments;

  /// Names of the environment variables it gets. The values are in the keychain
  /// and are not shown again.
  final Set<String> variables;

  /// Those of the [variables] that have no value yet.
  final Set<String> missing;

  /// The agent whose workspace it may read and change, at
  /// `ShellExecutor.workspacePath`. Null for none.
  final String? workspaceOf;

  /// The command as somebody would type it.
  String get line => [command, ...arguments].map(_quoted).join(' ');

  /// Whether [other] is the same program with the same access.
  bool isSame(McpProgram other) =>
      command == other.command &&
      arguments.length == other.arguments.length &&
      arguments.indexed.every((item) => item.$2 == other.arguments[item.$1]) &&
      variables.length == other.variables.length &&
      variables.containsAll(other.variables) &&
      workspaceOf == other.workspaceOf;

  static String _quoted(String word) =>
      RegExp(r'^[A-Za-z0-9_@%+=:,./${}~^-]+$').hasMatch(word)
      ? word
      : "'${word.replaceAll("'", r"'\''")}'";

  McpProgram copyWith({
    Set<String>? variables,
    String? Function()? workspaceOf,
  }) => McpProgram(
    command: command,
    arguments: arguments,
    variables: variables ?? this.variables,
    missing: missing,
    workspaceOf: workspaceOf == null ? this.workspaceOf : workspaceOf(),
  );
}

/// An MCP server the user added: one with an address, or a [program].
@immutable
final class McpServer {
  const McpServer({
    required this.name,
    required Uri this.url,
    this.title,
    this.headers = const {},
    this.isEnabled = true,
    this.agentIds,
    this.hasCredential = false,
    this.signIn = McpSignIn.none,
    this.wantsMore = false,
    this.state = McpConnectionState.off,
    this.toolCount = 0,
    this.error,
  }) : program = null,
       step = null;

  const McpServer.program({
    required this.name,
    required McpProgram this.program,
    this.title,
    this.isEnabled = true,
    this.agentIds,
    this.hasCredential = false,
    this.state = McpConnectionState.off,
    this.toolCount = 0,
    this.error,
    this.step,
  }) : url = null,
       signIn = McpSignIn.none,
       wantsMore = false,
       headers = const {};

  const McpServer._({
    required this.name,
    required this.url,
    required this.program,
    required this.title,
    required this.headers,
    required this.isEnabled,
    required this.agentIds,
    required this.hasCredential,
    required this.signIn,
    required this.wantsMore,
    required this.state,
    required this.toolCount,
    required this.error,
    required this.step,
  });

  /// Lowercase identifier; part of the tool names.
  final String name;

  /// What people call it, if that is more than [name] can say. It may change at
  /// any time, while [name] is part of rules and of old conversations.
  final String? title;

  /// Null for a program.
  final Uri? url;

  /// Null for a server with an address.
  final McpProgram? program;

  /// Names of the headers that go to [url] with every request, besides the
  /// token. Their values are in the keychain and are not shown again.
  final Set<String> headers;
  final bool isEnabled;

  /// Agents that may use it. Null means all, an empty set none.
  final Set<String>? agentIds;

  /// Whether its token is in the keychain, or for a program the values of its
  /// variables.
  final bool hasCredential;
  final McpSignIn signIn;

  /// Whether one of its tools needs more access than the user has given when
  /// they signed in. The others work.
  final bool wantsMore;
  final McpConnectionState state;
  final int toolCount;
  final String? error;

  /// Where a program is on its way, while it is
  /// [McpConnectionState.connecting].
  final McpStep? step;

  McpServer copyWith({
    String? Function()? title,
    Set<String>? headers,
    bool? isEnabled,
    Set<String>? Function()? agentIds,
    McpProgram? program,
    bool? hasCredential,
    McpSignIn? signIn,
    bool? wantsMore,
    McpConnectionState? state,
    int? toolCount,
    String? Function()? error,
    McpStep? Function()? step,
  }) => McpServer._(
    name: name,
    url: url,
    program: program ?? this.program,
    title: title == null ? this.title : title(),
    headers: headers ?? this.headers,
    isEnabled: isEnabled ?? this.isEnabled,
    agentIds: agentIds == null ? this.agentIds : agentIds(),
    hasCredential: hasCredential ?? this.hasCredential,
    signIn: signIn ?? this.signIn,
    wantsMore: wantsMore ?? this.wantsMore,
    state: state ?? this.state,
    toolCount: toolCount ?? this.toolCount,
    error: error == null ? this.error : error(),
    step: step == null ? this.step : step(),
  );
}
