import 'package:fc_core/fc_core.dart';

import '../api/tool.dart';

/// Optional facts about built-in tools that the pipeline asks for. They are
/// about single calls, which a `ToolDescriptor` cannot describe.
abstract interface class RunsShellCommands {
  /// The script of a call, or null when the call runs none.
  String? commandOf(JsonMap arguments);

  /// Where it starts, as an absolute path in the sandbox or one that begins
  /// with `~`.
  String directoryOf(JsonMap arguments);
}

/// A tool whose risk depends on its arguments.
abstract interface class HasVariableRisk {
  /// The least any call can do, which decides whether the tool is offered.
  ToolRisk get lowestRisk;
}

/// A tool that sometimes returns text from strangers.
abstract interface class HasVariableTrust {
  bool returnsUntrustedText(JsonMap arguments, ToolResult result);
}

/// A tool that splits long results into pages itself, so they are never moved
/// to a file.
abstract interface class PagesItsResults {}

/// A tool whose paths are not plain arguments.
abstract interface class NamesPaths {
  /// Every path a call touches, or null when they cannot be told apart from
  /// the rest of the workspace.
  List<String>? pathsOf(JsonMap arguments);
}

/// For arguments that can name the same thing in several ways: by argument, for
/// every item the names it has. An item that names nothing known has none.
typedef ArgumentNames = Map<String, List<List<String>>>;

/// A tool with such arguments. Rules of the user are compared with these names
/// too, so that another spelling does not get around them.
abstract interface class NamesTargets {
  ArgumentNames namesIn(JsonMap arguments);
}

/// A tool that uses an account of the owner. What it reads is private to
/// everybody else, whatever risk it has.
abstract interface class UsesOwnerAccount {}

/// A tool that is about the owner alone. People the owner lets write to the
/// agent do not get it, whatever the table of risks says.
abstract interface class OwnerOnly {}

/// A tool that can say why it is not available.
abstract interface class ExplainsAbsence {
  String? get absenceReason;
}
