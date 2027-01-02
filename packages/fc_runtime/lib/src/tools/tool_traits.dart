import 'package:fc_core/fc_core.dart';

import '../api/prompt.dart' show DeliveryTarget;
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

/// A tool that somebody else describes and may change. A standing permission is
/// for the tool as it was, which this scope names.
abstract interface class HasChangingDefinition {
  String get definitionScope;
}

/// A tool whose risk depends on its arguments.
abstract interface class HasVariableRisk {
  /// The least any call can do, which decides whether the tool is offered.
  ToolRisk get lowestRisk;
}

/// A tool with calls that do less in the conversation they come from, such as one
/// that touches only the chat it answers in anyway.
abstract interface class HasRiskByPlace {
  ToolRisk riskHere(JsonMap arguments, ToolContext context);
}

/// A tool whose descriptor describes its worst call.
abstract interface class HasVariableNeeds {
  bool needsForegroundFor(JsonMap arguments);

  bool hasUntrustedOutputFor(JsonMap arguments);

  bool isParallelSafeFor(JsonMap arguments);
}

/// A tool with calls that a person agrees to one by one: no mode, no rule and
/// no earlier answer stands in for that.
abstract interface class NeedsConsent {
  bool needsConsent(JsonMap arguments);
}

/// A tool with calls about things that are full of what strangers wrote, and
/// that cannot be used without reading it. An answer the user gave for longer,
/// or for a routine, stands for them after that too, which the card says.
abstract interface class KeepsAnswers {
  bool keepsAnswerAfterStrangers(JsonMap arguments);
}

/// A tool that sends something to whoever its calls name. What a routine may do
/// with it holds after the routine has read what strangers wrote, as long as the
/// user has chosen everybody who gets it.
abstract interface class NamesRecipients {
  /// Why the user cannot have chosen who gets what [arguments] send: whom that is
  /// about, and what the user can do. Null when they have, and when nothing is
  /// sent to anybody.
  String? strangeRecipient(JsonMap arguments, ChosenRecipients chosen);
}

/// A tool of [NamesRecipients] that reaches websites. The user can allow one for
/// a routine, instead of writing each address into its task.
abstract interface class ReachesSites {
  /// The address [arguments] are about, if a permission for its site would let
  /// them go on.
  Uri? addressOf(JsonMap arguments);
}

/// A tool of [NamesRecipients] with calls that name nobody the user could have
/// chosen. No permission of a routine holds for them after text of others.
abstract interface class MayLackRecipient {
  bool lacksRecipient(JsonMap arguments);
}

/// What the user has chosen for the routine that wants to send something.
abstract interface class ChosenRecipients {
  /// The chat its results go to.
  DeliveryTarget? get resultsGoTo;

  /// Whether the task has [words] in it, such as a name.
  bool names(String words);

  /// Whether the task has the email [address] in it, as a whole.
  bool namesMail(String address);

  /// Whether the task has the phone number [digits] in it, however it is written.
  bool namesNumber(String digits);

  /// Whether [url] is in the task, or on a site that the user has allowed for
  /// good.
  bool gives(Uri url);

  /// Whether anybody has written [url] here, also a page the routine has read.
  bool isWritten(Uri url);
}

/// A tool with calls of which only a look at the phone shows whether the owner
/// has to decide them there. See [ToolActionSummary.isDecidedOnPhone].
abstract interface class MayBeDecidedOnPhone {
  bool mayBeDecidedOnPhone(JsonMap arguments);
}

/// A tool that looks things up before it can say what a call does, such as the
/// title of an event or the present text of a file.
abstract interface class LooksUpCalls {
  /// Whether the scope of an answer is only known after [lookUp]. Then what
  /// `Tool.describe` says has none.
  bool get looksUpScope;

  /// Like `Tool.describe`, with what was found. Changes nothing, and throws
  /// nothing but a `CancelledException`.
  Future<ToolActionSummary> lookUp(JsonMap arguments, ToolContext context);
}

/// A tool that also takes calls in another form than its schema, such as one
/// with fewer levels for a small model.
abstract interface class TakesShortCalls {
  /// [arguments] in the form of the schema. They are brought into it before
  /// anything looks at them: the check, the rules and the card.
  JsonMap wholeCall(JsonMap arguments);
}

/// A tool that can write text the agent reads again in later conversations and
/// follows there: its memory, its skills, its instructions, a routine.
abstract interface class WritesStandingText {
  bool writesStandingText(JsonMap arguments, ToolContext context);
}

/// A tool that can change the list of tasks in `HEARTBEAT.md`.
abstract interface class TicksOffTasks {
  /// Whether the call does nothing to standing text but take lines out of that
  /// list or tick them off, which brings in no words of anybody.
  bool onlyTicksOff(JsonMap arguments, ToolContext context);
}

/// A tool that sometimes returns text from strangers.
abstract interface class HasVariableTrust {
  bool returnsUntrustedText(JsonMap arguments, ToolResult result);
}

/// Something a tool asks a server for.
final class WebRequest {
  const WebRequest(this.address, {this.additions = const []})
    : isInPage = false;

  /// Words for the page that is open. Which one that is only the tool knows.
  WebRequest.inPage(String text)
    : address = null,
      additions = [text],
      isInPage = true;

  /// The address that is asked for, the way the server gets it. Null when it
  /// cannot be told.
  final Uri? address;

  /// What goes along with it besides what every request has, such as headers or
  /// the words for a search field.
  final List<String> additions;
  final bool isInPage;
}

/// A tool that asks servers for something. What it asks for is a way out for
/// what the agent knows, although nothing is changed by it.
abstract interface class OpensAddresses {
  /// Empty for a call that sends more than an address anyway, which is asked
  /// about as that, and for one that does not work.
  List<WebRequest> requestsOf(JsonMap arguments);
}

/// A tool that splits long results into pages itself, so they are never moved
/// to a file.
abstract interface class PagesItsResults {}

/// A tool whose failures are as long and as useful as its results, such as the
/// output of a command that did not work. It fits them itself, and they are not
/// cut like the error of another tool.
abstract interface class FitsItsFailures {}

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

/// A tool that is not known to be [OwnerOnly] before it is there.
abstract interface class MayBeOwnerOnly {
  bool get isOwnerOnly;
}

/// A tool that uses things the user allows by name, such as apps.
abstract interface class UsesNamedThings {
  /// The first word of the scopes that name them, or null where there are none.
  String? get namingAction;
}

/// A tool that may have to be set up before it can do anything. The call that does
/// it changes the phone, so the owner agrees to it on its card, whatever else is
/// allowed; nobody else and no routine starts it, and a no counts for the turn.
abstract interface class NeedsSetUp {
  bool get needsSetUp;
}

/// A tool that can say why it is not available, or not all of it.
abstract interface class ExplainsAbsence {
  String? get absenceReason;
}

/// A tool of which a part works while something is missing for the rest.
abstract interface class WorksInPart {
  /// What is missing for this call, or null when it can run. Said before anybody
  /// is asked for permission.
  String? missingFor(JsonMap arguments);
}

extension ToolFacts on Tool {
  bool get isSetUpFirst => switch (this) {
    final NeedsSetUp tool => tool.needsSetUp,
    _ => false,
  };

  bool get isForOwnerOnly => switch (this) {
    OwnerOnly() => true,
    final MayBeOwnerOnly tool => tool.isOwnerOnly,
    _ => false,
  };

  ToolRisk riskIn(JsonMap arguments, ToolContext context) => switch (this) {
    final HasRiskByPlace tool => tool.riskHere(arguments, context),
    _ => riskOf(arguments),
  };

  String? get namingAction => switch (this) {
    final UsesNamedThings tool => tool.namingAction,
    _ => null,
  };

  bool needsForegroundFor(JsonMap arguments) => switch (this) {
    final HasVariableNeeds tool => tool.needsForegroundFor(arguments),
    _ => descriptor.needsForeground,
  };

  bool hasUntrustedOutputFor(JsonMap arguments) => switch (this) {
    final HasVariableNeeds tool => tool.hasUntrustedOutputFor(arguments),
    _ => descriptor.hasUntrustedOutput,
  };

  bool isParallelSafeFor(JsonMap arguments) => switch (this) {
    final HasVariableNeeds tool => tool.isParallelSafeFor(arguments),
    _ => descriptor.isParallelSafe,
  };
}

/// The texts of a path argument, which holds one path or a list of them.
List<String> pathsIn(Object? argument) => switch (argument) {
  final String path => [path],
  final List<Object?> paths => [...paths.whereType<String>()],
  _ => const [],
};

/// The value of `action` that all [operations] of a call have, or null.
String? commonAction(List<JsonMap> operations) =>
    switch ({for (final item in operations) item.str('action')}) {
      final actions when actions.length == 1 => actions.single,
      _ => null,
    };
