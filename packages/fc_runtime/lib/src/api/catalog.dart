import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'channel_fault.dart';
import 'cron.dart';
import 'message_change.dart';
import 'principal.dart';
import 'prompt.dart';
import 'tool.dart';

/// A slash command.
@immutable
final class CommandInfo {
  const CommandInfo({
    required this.name,
    required this.description,
    this.arguments = '',
    this.category = 'Session',
    this.aliases = const [],
    this.surfaces = const {Surface.app, Surface.client, Surface.directMessage},
    this.needsOwner = false,
    this.isForMessengerOwner = false,
    this.isForOwnerInGroup = false,
  });

  /// Without the slash.
  final String name;
  final String description;

  /// Hint such as `<model>`.
  final String arguments;

  /// A stable English word, not for people.
  final String category;
  final List<String> aliases;
  final Set<Surface> surfaces;

  /// Whether only principals that may administer can run it.
  final bool needsOwner;

  /// Whether the owner may also use it from their direct chat in a messenger,
  /// where they can approve what an agent does but not administer.
  final bool isForMessengerOwner;

  /// Whether the owner may also use it in a group, because everybody there may
  /// read what it answers.
  final bool isForOwnerInGroup;
}

/// What running a slash command led to.
@immutable
sealed class CommandOutcome {
  const CommandOutcome();
}

/// Text to show in the chat. It is not stored and the model never sees it.
final class CommandReply extends CommandOutcome {
  const CommandReply(this.text, {this.isError = false, this.files = const []});

  final String text;
  final bool isError;

  /// Files that go with the text where the chat can carry them, as a messenger
  /// can. The text says where they are for those that cannot.
  final List<MediaPart> files;
}

/// The command stands for a prompt, which the caller must submit.
final class CommandPrompt extends CommandOutcome {
  const CommandPrompt(
    this.text, {
    this.display,
    this.notice,
    this.attachments = const [],
  });

  final String text;

  /// What to show in the chat instead of [text]: the caller passes it on as
  /// `PromptSubmission.displayText`.
  final String? display;

  /// A line for the user, shown once and not stored.
  final String? notice;
  final List<Attachment> attachments;
}

/// The conversation continues in another session.
final class CommandSession extends CommandOutcome {
  const CommandSession(this.sessionId, {this.text = ''});

  final String sessionId;
  final String text;
}

/// No such command. The caller may treat the line as an ordinary message.
final class CommandUnknown extends CommandOutcome {
  const CommandUnknown();
}

/// A skill: instructions the agent reads when a task calls for them, in the
/// agentskills.io format.
@immutable
final class SkillInfo {
  const SkillInfo({
    required this.name,
    required this.description,
    required this.origin,
    this.category = '',
    this.version = '',
    this.isEnabled = true,
    this.isPinned = false,
    this.isRevoked = false,
    this.unavailableReason,
    this.need,
    this.programs = const [],
    this.sourceUrl,
    this.reference,
    this.path = '',
    this.files = const [],
    this.useCount = 0,
    this.lastUsedAt,
    this.warnings = const [],
  });

  final String name;
  final String description;

  /// `bundled`, `user`, `agent` or `hub`.
  final String origin;
  final String category;
  final String version;
  final bool isEnabled;

  /// Never changed or archived by the agent.
  final bool isPinned;

  /// It comes from a repository that is known for harmful skills. Then it is off
  /// and cannot be turned on.
  final bool isRevoked;

  /// Why it cannot work on this phone, such as "Needs the Linux sandbox".
  final String? unavailableReason;

  /// The same for an app, which can lead to what is missing. There whenever
  /// [unavailableReason] is.
  final SkillNeed? need;

  /// The programs it says that it runs. Each entry has those of which one is
  /// enough. Whether they are there is not known, and it is no reason against
  /// the skill: a tool of the agent can often do the same.
  final List<List<String>> programs;
  final String? sourceUrl;

  /// What was asked for to install it, as in [SkillListing.reference].
  final String? reference;

  /// Directory of the skill.
  final String path;

  /// Supporting files, relative to [path].
  final List<String> files;
  final int useCount;
  final DateTime? lastUsedAt;

  /// What the check of a downloaded skill found, as sentences for the user. Such
  /// a skill is off until the user turns it on.
  final List<String> warnings;
}

/// What a skill needs and does not find on this phone.
@immutable
final class SkillNeed {
  const SkillNeed(this.kind, {this.names = const []});

  final SkillNeedKind kind;

  /// The systems it is made for, or the tools and toolsets that are missing.
  final List<String> names;
}

enum SkillNeedKind {
  /// Another system than that of this phone, which cannot run it at all.
  platform,

  /// The Linux environment, which this phone can have.
  linux,

  /// Tools that are turned off or do not work at the moment.
  tools,
}

/// How a skill could be rewritten so that it works on this phone.
typedef SkillProposal = ({
  /// The `SKILL.md` it was made from.
  String original,

  /// The new one. Null when the model sees no way.
  String? text,

  /// From one to the other, in the unified format.
  String changes,

  /// Why there is no [text], in the words of the model.
  String? reason,

  /// What also the new one would not find here.
  SkillNeed? stillNeeds,

  /// What the check says about the new one.
  List<String> warnings,
});

/// A skill that can be installed.
@immutable
final class SkillListing {
  const SkillListing({
    required this.reference,
    required this.name,
    required this.description,
    this.author = '',
    this.version = '',
    this.isVerified = false,
    this.installCount,
  });

  /// What to pass to install it.
  final String reference;
  final String name;
  final String description;
  final String author;
  final String version;
  final bool isVerified;
  final int? installCount;
}

/// What a rule in the setting `approvals.tools` says, strictest last.
enum RuleEffect {
  allow,
  ask,
  deny;

  /// What is not understood forbids: a mistake in a safety rule must not open
  /// anything.
  factory RuleEffect.of(Object? setting) =>
      values.asNameMap()['$setting'.trim().toLowerCase()] ?? deny;
}

/// A tool as offered to an agent.
@immutable
final class ToolView {
  const ToolView({
    required this.descriptor,
    required this.isEnabled,
    required this.isAvailable,
    this.unavailableReason,
    this.rule,
  });

  final ToolDescriptor descriptor;

  /// Whether the user lets this agent use it.
  final bool isEnabled;

  /// Whether it can work on this phone right now.
  final bool isAvailable;

  /// What is missing for it, or, when it is available, for a part of it.
  final String? unavailableReason;

  /// Whether nothing is missing for anything it does.
  bool get isComplete => isAvailable && unavailableReason == null;

  /// What the rules for all agents say about every call of it. Null when no rule
  /// is about it.
  final RuleEffect? rule;
}

/// Why a standing permission has no effect although it is kept.
enum PermissionGap {
  /// The user has turned the tools off for this agent.
  toolsOff,

  /// The server that has the tool changed it. A permission is for the tool as it
  /// was.
  toolChanged,
}

/// A standing "always allow" answer the user can take back.
@immutable
final class ApprovalRule {
  const ApprovalRule({
    required this.id,
    required this.agentId,
    required this.toolName,
    required this.scope,
    required this.label,
    required this.createdAt,
    this.lastUsedAt,
    this.routineId,
    this.ruleForAll,
    this.gap,
    this.reachesRoutines = true,
  });

  /// What the switch of a tool on the page of [routine] stands for.
  factory ApprovalRule.inRoutine(
    CronJob routine,
    String toolName, {
    required DateTime createdAt,
    String scope = '',
    String? label,
  }) => ApprovalRule(
    id: newUuidHex(),
    agentId: routine.agentId,
    routineId: routine.id,
    toolName: toolName,
    scope: scope,
    label: label ?? '$toolName in the routine "${routine.name}"',
    createdAt: createdAt,
  );

  /// A permission of [routine] to open whatever address of [site].
  factory ApprovalRule.forSite(
    CronJob routine,
    String site, {
    required DateTime createdAt,
  }) => ApprovalRule.inRoutine(
    routine,
    ofSites,
    scope: scopeOfSite(site),
    label: site,
    createdAt: createdAt,
  );

  /// Stands instead of a tool in a permission to open whatever address of a site.
  /// It counts for all tools that open addresses.
  static const String ofSites = 'web_address';

  static String scopeOfSite(String site) => '$_opening$site';
  static const String _opening = 'open ';

  final String id;
  final String agentId;
  final String toolName;

  /// The site this permission is for, if it is one of these.
  String? get site => toolName == ofSites && scope.startsWith(_opening)
      ? scope.substring(_opening.length)
      : null;

  /// Matches `ToolActionSummary.scope` or one of its `grants`. Empty for a rule
  /// of a routine that covers everything the tool does there.
  final String scope;
  final String label;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  /// The only routine this holds for. Null for a rule that holds whenever the
  /// owner asks, and in all routines.
  final String? routineId;

  /// What the setting `approvals.tools` says about every call of the tool, for all
  /// agents. Not stored. This permission has no effect while that is
  /// [RuleEffect.ask] or [RuleEffect.deny].
  final RuleEffect? ruleForAll;

  /// What else keeps this permission from having an effect. Not stored.
  final PermissionGap? gap;

  /// Whether a routine could use the tool at all. Without that, a permission that
  /// is not about one routine counts only in conversations. Not stored.
  final bool reachesRoutines;

  /// Whether it has an effect at the moment, as far as the user can change that.
  bool get counts =>
      gap == null &&
      ruleForAll != RuleEffect.ask &&
      ruleForAll != RuleEffect.deny;

  /// The same permission with what is true about it now.
  ApprovalRule told({
    required RuleEffect? ruleForAll,
    PermissionGap? gap,
    bool reachesRoutines = true,
  }) => ApprovalRule(
    id: id,
    agentId: agentId,
    toolName: toolName,
    scope: scope,
    label: label,
    createdAt: createdAt,
    lastUsedAt: lastUsedAt,
    routineId: routineId,
    ruleForAll: ruleForAll,
    gap: gap,
    reachesRoutines: reachesRoutines,
  );
}

/// How an account at a model provider can be connected.
enum ProviderAuth { none, apiKey, browser, deviceCode }

/// What happens to the keys of a provider when another one arrives.
enum KeyPlace {
  /// It is the only one from now on. Every other key and sign-in of the provider
  /// is deleted, so that one that leaked is out of use.
  only,

  /// It is used first; the others stay.
  first,

  /// It takes over while the others are refused, at their limit or out of
  /// credit.
  reserve,
}

/// A key or sign-in that is stored for a provider.
@immutable
final class ProviderKey {
  const ProviderKey({
    required this.id,
    required this.label,
    this.isSignedIn = false,
    this.keyEnd,
    this.hasProblem = false,
    this.isPaused = false,
    this.rest,
  });

  /// For `ModelService.removeKey` and `changeKey`.
  final String id;

  /// The account, a name somebody gave it, or the key with its middle hidden.
  final String label;
  final bool isSignedIn;

  /// As in [ProviderView.keyEnd].
  final String? keyEnd;

  /// It is the one that [ProviderView.problem] is about.
  final bool hasProblem;

  /// The user keeps it, but it is not used.
  final bool isPaused;

  /// Set after it failed: it is tried again later, and the others go first.
  final CredentialRest? rest;
}

/// A model provider and whether it works.
@immutable
final class ProviderView {
  const ProviderView({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.auth,
    required this.isConfigured,
    this.isCustom = false,
    this.accountLabel,
    this.keyUrl,
    this.billingUrl,
    this.problem,
    this.modelCount = 0,
    this.summary,
    this.keyHint,
    this.isLocal = false,
    this.isFreeToTry = false,
    this.hasCredit,
    this.isSignedIn = false,
    this.signedInAs,
    this.keyEnd,
    this.keys = const [],
  });

  final String id;
  final String name;
  final Uri baseUrl;
  final Set<ProviderAuth> auth;
  final bool isConfigured;

  /// Added by the user, such as a local Ollama server.
  final bool isCustom;

  /// Which account or key is in use, masked: `sk-…3fA9`. [isSignedIn],
  /// [signedInAs] and [keyEnd] say the same in parts.
  final String? accountLabel;

  /// Page where the user can create a key.
  final Uri? keyUrl;

  /// Page where the user sees what they pay and can add credit. Null for a
  /// server the user added.
  final Uri? billingUrl;

  /// Why the last call failed, if it did for a reason the user can fix.
  final LlmException? problem;
  final int modelCount;

  /// One line in English for somebody who has never heard of it. Null for a
  /// server the user added.
  final String? summary;

  /// What its keys look like, such as `sk-or-…`.
  final String? keyHint;

  /// Runs in the user's own network, or on this phone.
  final bool isLocal;

  /// Answers within limits before anybody pays.
  final bool isFreeToTry;

  /// Whether models with a price answered when the account was connected: false
  /// for one that has never bought credit or has used it up. Null when the
  /// provider did not say, and after a restart.
  final bool? hasCredit;

  /// Connected with a sign-in in the browser instead of a key.
  final bool isSignedIn;

  /// The account of a sign-in, such as an email address, if the provider told
  /// it.
  final String? signedInAs;

  /// The last characters of the key in use. Null without a key, and for one so
  /// short that they would give it away.
  final String? keyEnd;

  /// All that is stored for its server, in the order they are used. What is said
  /// above about a key or a sign-in is about the first.
  final List<ProviderKey> keys;

  /// Whether the server runs on this phone itself.
  bool get isOnThisPhone => const {
    'localhost',
    '127.0.0.1',
    '::1',
  }.contains(baseUrl.host.toLowerCase());
}

/// A sign-in in progress.
@immutable
final class ProviderLogin {
  const ProviderLogin({
    required this.id,
    required this.providerId,
    required this.url,
    required this.expiresAt,
    this.userCode,
    this.redirectScheme,
  });

  final String id;
  final String providerId;

  /// Page to open in the system browser.
  final Uri url;

  /// Code to type there, with device sign-in.
  final String? userCode;

  /// Set when the browser returns to the app, which must then pass the whole
  /// URL to `ModelService.finishLogin`.
  final String? redirectScheme;
  final DateTime expiresAt;
}

/// A messaging channel and its connection.
@immutable
final class ChannelView {
  const ChannelView({
    required this.id,
    required this.name,
    required this.isConfigured,
    required this.isEnabled,
    required this.state,
    this.accountName,
    this.detail,
    this.fault,
    this.faultDetails = const [],
    this.lastActivityAt,
    this.pendingPairings = 0,
    this.names = const {},
    this.unclaimed = const [],
    this.isOwnerKnown = true,
    this.changes = const {},
    this.listsGroups = false,
  });

  /// `telegram`, `discord`, `slack`, `signal` or `whatsapp`.
  final String id;
  final String name;
  final bool isConfigured;
  final bool isEnabled;

  /// `off`, `connecting`, `connected`, `reconnecting`, `needs_attention`.
  final String state;

  /// The bot or number in use.
  final String? accountName;

  /// What to do about it, when [needsOwner]. An English sentence; [fault] says
  /// the same for programs.
  final String? detail;
  final ChannelFault? fault;

  /// What [fault] is about, such as the names of missing rights.
  final List<String> faultDetails;
  final DateTime? lastActivityAt;

  /// Unknown senders waiting for the owner to accept them.
  final int pendingPairings;

  /// What the people and groups in the settings of the channel call themselves,
  /// by id, as far as it is known. Anybody can take any name, so show the id as
  /// well where it matters.
  final Map<String, String> names;

  /// Those who could be the owner, while nobody has said who it is: the people who
  /// may write, and whoever wrote to version 1 where it answered everybody. Empty
  /// once [isOwnerKnown].
  final List<String> unclaimed;

  /// Whether the owner has said which accounts there are theirs, maybe none. Until
  /// then the agent takes them for somebody else.
  final bool isOwnerKnown;

  /// What can be done there with a message after it was sent.
  final Set<MessageAct> changes;

  /// Whether `ChannelHub.groupsOf` works for it.
  final bool listsGroups;

  /// Whether something does not work until the owner does something about it. A
  /// messenger can be connected all the same, and only a part of it is missing.
  bool get needsOwner =>
      isEnabled && (state == 'needs_attention' || fault != null);
}

/// Entry of a workspace directory.
@immutable
final class FileEntry {
  const FileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.bytes,
    required this.modifiedAt,
  });

  final String name;

  /// Relative to the workspace, with forward slashes.
  final String path;
  final bool isDirectory;
  final int bytes;
  final DateTime modifiedAt;
}

/// Token use of one model on one day.
@immutable
final class UsageRow {
  const UsageRow({
    required this.day,
    required this.agentId,
    required this.model,
    required this.source,
    required this.usage,
    this.costUsd,
  });

  /// Local calendar day, `2026-12-26`.
  final String day;
  final String agentId;
  final ModelRef model;

  /// Origin of the sessions; see `SessionSource`.
  final String source;
  final LlmUsage usage;

  /// An estimate; null when the price is unknown.
  final double? costUsd;
}

/// Result of reading the configuration.
@immutable
final class ConfigSnapshot {
  const ConfigSnapshot({required this.values, required this.hash});

  final JsonMap values;

  /// Changes whenever any value does. Pass it back when writing.
  final String hash;
}
