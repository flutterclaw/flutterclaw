import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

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
  });

  /// Without the slash.
  final String name;
  final String description;

  /// Hint such as `<model>`.
  final String arguments;
  final String category;
  final List<String> aliases;
  final Set<Surface> surfaces;

  /// Whether only principals that may administer can run it.
  final bool needsOwner;
}

/// What running a slash command led to.
@immutable
sealed class CommandOutcome {
  const CommandOutcome();
}

/// Text to show in the chat. It is not stored and the model never sees it.
final class CommandReply extends CommandOutcome {
  const CommandReply(this.text, {this.isError = false});

  final String text;
  final bool isError;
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
    this.unavailableReason,
    this.sourceUrl,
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

  /// Why it cannot work on this phone, such as "Needs a Linux sandbox".
  final String? unavailableReason;
  final String? sourceUrl;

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

/// A tool as offered to an agent.
@immutable
final class ToolView {
  const ToolView({
    required this.descriptor,
    required this.isEnabled,
    required this.isAvailable,
    this.unavailableReason,
  });

  final ToolDescriptor descriptor;

  /// Whether the user lets this agent use it.
  final bool isEnabled;

  /// Whether it can work on this phone right now.
  final bool isAvailable;
  final String? unavailableReason;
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
  });

  final String id;
  final String agentId;
  final String toolName;

  /// Matches `ToolActionSummary.scope`.
  final String scope;
  final String label;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
}

enum McpConnectionState { off, connecting, ready, needsLogin, failed }

/// An MCP server the user added. Only HTTP servers are supported: a phone app
/// cannot start other programs.
@immutable
final class McpServer {
  const McpServer({
    required this.name,
    required this.url,
    this.isEnabled = true,
    this.agentIds,
    this.hasCredential = false,
    this.state = McpConnectionState.off,
    this.toolCount = 0,
    this.error,
  });

  /// Lowercase identifier; part of the tool names.
  final String name;
  final Uri url;
  final bool isEnabled;

  /// Agents that may use it. Null means all, an empty set none.
  final Set<String>? agentIds;
  final bool hasCredential;
  final McpConnectionState state;
  final int toolCount;
  final String? error;
}

/// How an account at a model provider can be connected.
enum ProviderAuth { none, apiKey, browser, deviceCode }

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
    this.problem,
    this.modelCount = 0,
  });

  final String id;
  final String name;
  final Uri baseUrl;
  final Set<ProviderAuth> auth;
  final bool isConfigured;

  /// Added by the user, such as a local Ollama server.
  final bool isCustom;

  /// Which account or key is in use, masked: `sk-…3fA9`.
  final String? accountLabel;

  /// Page where the user can create a key.
  final Uri? keyUrl;

  /// Why the last call failed, if it did for a reason the user can fix.
  final LlmException? problem;
  final int modelCount;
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
    this.lastActivityAt,
    this.pendingPairings = 0,
  });

  /// `telegram`, `discord`, `slack`, `signal`, `whatsapp`.
  final String id;
  final String name;
  final bool isConfigured;
  final bool isEnabled;

  /// `off`, `connecting`, `connected`, `reconnecting`, `needs_attention`.
  final String state;

  /// The bot or number in use.
  final String? accountName;

  /// What to do about it, when [state] is `needs_attention`.
  final String? detail;
  final DateTime? lastActivityAt;

  /// Unknown senders waiting for the owner to accept them.
  final int pendingPairings;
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
