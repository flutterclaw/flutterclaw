import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'principal.dart';

/// What a tool call can do to the user. Decides whether it needs approval.
enum ToolRisk {
  /// Reads the workspace, the web or harmless device state.
  read,

  /// Reads something personal: location, contacts, health, photos, screen.
  readPrivate,

  /// Changes data on this phone and can be undone.
  write,

  /// Runs commands inside the Linux sandbox.
  sandbox,

  /// Leaves the phone: messages, e-mail, calls, requests that change remote
  /// state.
  outbound,

  /// Deletes data, or operates other apps and settings.
  control,

  /// Spends money.
  spend;

  /// Whether a call changes anything, so that a second one may do harm.
  bool get hasEffects => index >= write.index;
}

/// Groups of tools that are offered, hidden and allowed together. The names are
/// stable identifiers; the UI has localized titles for them.
@immutable
final class Toolset {
  const Toolset(this.id, this.description);

  final String id;

  /// One line for the model and for remote clients.
  final String description;
}

/// Immutable facts about a tool.
@immutable
final class ToolDescriptor {
  const ToolDescriptor({
    required this.name,
    required this.description,
    required this.parameters,
    required this.toolset,
    this.risk = ToolRisk.read,
    this.isEager = false,
    this.isParallelSafe = false,
    this.hasUntrustedOutput = false,
    this.needsForeground = false,
    this.waitsForUser = false,
    this.timeout = const Duration(minutes: 2),
    this.surfaces,
    this.pathArguments = const [],
    this.shortSpec,
  });

  factory ToolDescriptor.fromJson(JsonMap json) => ToolDescriptor(
    name: json.requireStr('name'),
    description: json.str('description') ?? '',
    parameters:
        json.object('parameters') ?? const {'type': 'object', 'properties': {}},
    toolset: json.str('toolset') ?? 'device',
    risk: ToolRisk.values.asNameMap()[json.str('risk')] ?? ToolRisk.control,
    isEager: json.flag('eager'),
    isParallelSafe: json.flag('parallel'),
    hasUntrustedOutput: json.flag('untrusted'),
    needsForeground: json.flag('foreground'),
    waitsForUser: json.flag('waits'),
    timeout: Duration(milliseconds: json.integer('timeout_ms') ?? 120000),
    surfaces: json['surfaces'] == null
        ? null
        : {
            for (final name in json.strings('surfaces'))
              ?Surface.values.asNameMap()[name],
          },
    pathArguments: json.strings('paths'),
  );

  /// `snake_case`, at most 64 characters.
  final String name;
  final String description;

  /// JSON Schema of the arguments; always an object schema.
  final JsonMap parameters;

  /// Id of its [Toolset].
  final String toolset;

  /// The highest risk of any call. A tool with an `action` argument can lower
  /// it per call in [Tool.riskOf].
  final ToolRisk risk;

  /// Whether the model sees the schema from the start. Everything else is found
  /// through `tool_search`, which keeps the prompt small.
  final bool isEager;

  /// Whether calls may run at the same time as others.
  final bool isParallelSafe;

  /// Whether the output comes from strangers and must be wrapped as data.
  final bool hasUntrustedOutput;

  /// Whether the app must be on screen.
  final bool needsForeground;

  /// Whether a call that [needsForeground] asks the user to come when the app is
  /// not on screen, instead of being refused.
  final bool waitsForUser;
  final Duration timeout;

  /// Surfaces that may use the tool. Null leaves it to the policy.
  final Set<Surface>? surfaces;

  /// What a small model reads instead, where the whole would take too much of its
  /// window. The tool has to understand calls of this form as well. Only for tools of
  /// the runtime itself: [toJson] leaves it out.
  final ToolSpec? shortSpec;

  /// Names of the arguments that hold workspace paths. Parallel calls are
  /// allowed when their paths do not overlap.
  final List<String> pathArguments;

  ToolSpec get spec =>
      ToolSpec(name: name, description: description, parameters: parameters);

  JsonMap toJson() => withoutNulls({
    'name': name,
    'description': description,
    'parameters': parameters,
    'toolset': toolset,
    'risk': risk.name,
    'eager': isEager,
    'parallel': isParallelSafe,
    'untrusted': hasUntrustedOutput,
    'foreground': needsForeground,
    'waits': waitsForUser,
    'timeout_ms': timeout.inMilliseconds,
    'surfaces': surfaces == null ? null : [for (final s in surfaces!) s.name],
    'paths': pathArguments,
  });
}

/// The situation a tool runs in.
@immutable
final class ToolContext {
  const ToolContext({
    required this.agentId,
    required this.principal,
    required this.workspace,
    required this.cancel,
    this.sessionId,
    this.callId,
    this.turnId,
    this.onProgress,
    this.keepsToSite = false,
    this.say = const Phrases(),
  });

  final String agentId;

  /// Null when a client calls the tool directly, outside a conversation.
  final String? sessionId;
  final String? callId;
  final String? turnId;
  final Principal principal;

  /// Absolute path file tools are confined to.
  final String workspace;
  final CancelToken cancel;
  final void Function(ToolProgress progress)? onProgress;

  /// Whether the call sends something the agent has put together itself after
  /// it read text of strangers. It is allowed for the sites it names, so no
  /// redirect may take it to another one.
  final bool keepsToSite;

  /// For what the user reads of the result, not the model.
  final Phrases say;
}

@immutable
final class ToolProgress {
  const ToolProgress({this.message, this.output, this.fraction});

  /// Replaces the previous message.
  final String? message;

  /// Appended to the live output, such as terminal text.
  final String? output;

  /// Between 0 and 1.
  final double? fraction;
}

/// What a tool returns.
@immutable
final class ToolResult {
  const ToolResult({
    required this.text,
    this.isError = false,
    this.media = const [],
    this.summary,
    this.data = const {},
    this.wasExecuted = true,
    this.isUnknown = false,
    this.quotesOthers = false,
    this.quote = '',
    this.isForUser = false,
  });

  /// A successful result with structured content, encoded as compact JSON.
  factory ToolResult.json(JsonMap value, {String? summary}) =>
      ToolResult(text: canonicalJson(value), summary: summary, data: value);

  const ToolResult.error(
    this.text, {
    this.wasExecuted = true,
    this.isUnknown = false,
    this.quotesOthers = false,
    this.summary,
    this.data = const {},
  }) : quote = '',
       isError = true,
       media = const [],
       isForUser = false;

  /// What the model reads.
  final String text;
  final bool isError;
  final List<MediaPart> media;

  /// Whether [media] goes to the user with the answer. Otherwise only the model
  /// looks at it, as at a photo it asked for.
  final bool isForUser;

  /// One short line for the UI, such as "Found: 12", in the language of the user.
  final String? summary;

  /// Structured details for the UI, such as a diff. Not sent to the model.
  final JsonMap data;

  /// False when the call was refused before it could have any effect.
  final bool wasExecuted;

  /// Whether a call with effects was sent or started and nobody learned how it
  /// ended. [wasExecuted] is true then. The model is told not to take it for an
  /// ordinary failure, and [text] counts as ours unless [quotesOthers] is set.
  final bool isUnknown;

  /// Whether [text] has words of others although the call was not carried out
  /// or its answer never came, such as the reason a service gives for a refusal.
  final bool quotesOthers;

  /// Words of others that the model reads below [text], marked as data. [text]
  /// stays our own, so that the model may follow what it says.
  final String quote;
}

/// What the user is asked to allow. Built from the arguments by the tool, so
/// the model cannot word its own request.
@immutable
final class ToolActionSummary {
  const ToolActionSummary({
    required this.action,
    required this.explanation,
    this.scope,
    this.scopeLabel,
    this.facts = const ActionFacts(),
    this.grants = const {},
    this.isDecidedOnPhone = false,
    this.standsAfterStrangers = false,
    this.obstacle,
  });

  /// Everything there is to know, for a reader who sees nothing else.
  final String action;

  /// One sentence on what kind of thing this is.
  final String explanation;

  /// Identifies what a "session" or "always" answer covers. Null offers only
  /// one-time approval.
  final String? scope;

  /// The same in words, such as "messages to Ana".
  final String? scopeLabel;

  /// Parts of [action] by themselves, for clients that lay them out.
  final ActionFacts facts;

  /// For a call that lets the agent use several things until it is done, such as
  /// apps: each with its scope and that scope in words. An answer covers them
  /// all, is kept for each of them by itself, and counts instead of [scope].
  ///
  /// "Once" means until the turn ends. Such an answer also stands after the
  /// agent has read text of strangers: what it uses is full of that, and
  /// [explanation] has to say so.
  final Map<String, String> grants;

  /// Whether only the owner can allow this, with this phone in their hands. No
  /// mode, no rule for the tool and no second model stands in for them, and
  /// nobody allows it from a messenger or another machine. An answer they have
  /// kept counts as always.
  final bool isDecidedOnPhone;

  /// Whether an answer kept for [scope] also counts after the agent has read
  /// text of strangers, as one for [grants] does. For what cannot be done
  /// without reading such text first, like using a web page. "Once" is once, and
  /// [explanation] has to say what the kept answer means.
  final bool standsAfterStrangers;

  /// Why the call could do nothing now, whatever the user says. Nobody is asked
  /// about such a call, and the agent reads this at once. Null when it could.
  final String? obstacle;

  /// Everything an answer that is kept covers.
  Map<String, String> get kept =>
      grants.isNotEmpty ? grants : {?scope: scopeLabel ?? ''};
}

/// What is known about an action, apart from its text. Everything is optional:
/// a tool leaves out what it cannot tell.
@immutable
final class ActionFacts {
  const ActionFacts({
    this.operation,
    this.content,
    this.recipients = const [],
    this.path,
    this.diff,
    this.site,
    this.runsOn,
    this.canBeUndone,
  });

  /// Which of the things a tool can do, such as `delete`: the value of its
  /// argument `action`.
  final String? operation;

  /// The action without what the other facts say: the text of the message, the
  /// details of the event. Null when the whole action is needed.
  final String? content;

  /// Who gets it, as the user knows them: names and numbers.
  final List<String> recipients;

  /// The file or files that change, in the workspace.
  final String? path;

  /// The change of a file as a unified diff. A long one is cut, with a last line
  /// that says how much is missing.
  final String? diff;

  /// Host a request goes to.
  final String? site;

  /// Where it happens when that is not the phone itself: the sandbox, an MCP
  /// server.
  final String? runsOn;

  /// Null when unknown.
  final bool? canBeUndone;
}

/// Something the agent can do.
abstract base class Tool {
  const Tool();

  ToolDescriptor get descriptor;

  String get name => descriptor.name;

  /// Whether the tool can work right now: account configured, permission
  /// obtainable, sandbox ready. Unavailable tools are not offered.
  bool isAvailable(Principal principal) => true;

  /// The risk of this particular call.
  ToolRisk riskOf(JsonMap arguments) => descriptor.risk;

  /// Describes this call to the user, from the [arguments] alone.
  ToolActionSummary describe(JsonMap arguments, Phrases say);

  /// Runs the tool. [arguments] were checked against the schema's required keys
  /// and top-level types. Expected failures are returned as an error result;
  /// exceptions are turned into one, with a generic text.
  Future<ToolResult> run(JsonMap arguments, ToolContext context);
}
