/// What a stored row of Hermes means in a chat.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';

/// The part a row plays.
enum RowRole {
  /// The user, or somebody else, said it.
  user,

  /// The user said it while the agent worked.
  steering,

  /// It made the agent work without anybody having said something.
  hiddenPrompt,

  /// A remark that starts a turn of its own, such as the end of a background
  /// task.
  wakeUp,

  /// A remark between two turns.
  notice,

  /// The agent wrote, thought or used tools.
  agent,

  /// The result of a tool.
  toolResult,

  /// Why a turn has no answer.
  failure,

  /// A summary that stands for older messages.
  summary,

  /// Nothing to show and nothing to take notice of.
  nothing;

  /// Whether a turn can begin with it.
  bool get canStartTurn =>
      this == user || this == hiddenPrompt || this == wakeUp;

  /// Whether a turn made it.
  bool get isWork => this == agent || this == toolResult || this == failure;

  /// Whether it always has a place in the chat. A summary has none when it
  /// stands in the middle of a turn.
  bool get hasPlace => this != summary && this != nothing;

  /// Whether it is a part of a turn that nobody else knows by another name.
  bool get isOfNobody => isWork || this == hiddenPrompt || this == wakeUp;
}

/// Prompts of older servers that carry no mark.
final RegExp _machinery = RegExp(
  r'^\s*\[(?:System:|Background process\b[^\]]*heartbeat)',
);

/// Whether a turn with this display kind begins with a remark of the machine
/// instead of something the user said.
bool isRemark(String? displayKind) => const {
  'auto_continue',
  'process_complete',
  'async_delegation_complete',
}.contains(displayKind);

/// Reads the fields that rows of all versions have, and those that
/// [HermesMessage] leaves in its raw form.
extension RowFacts on HermesMessage {
  /// Some servers send it as JSON inside a string.
  JsonMap get metadata =>
      raw.object('display_metadata') ??
      tryDecodeJsonObject(raw.str('display_metadata')) ??
      const {};

  /// What became of sending it to a messenger, if it is not there.
  Undelivered? get undelivered => switch (metadata.object('delivery')) {
    {'channel': final String channel} && final fate => Undelivered(
      channel: channel,
      state:
          UndeliveredState.values.asNameMap()[fate.str('status')] ??
          UndeliveredState.unknown,
      reason: fate.text('reason'),
    ),
    _ => null,
  };

  RowRole get part {
    if (raw.str('row_kind') == 'compaction' ||
        raw.flag('_compressed_summary') ||
        raw.integer('_compressed_summary') == 1) {
      return RowRole.summary;
    }
    switch (role) {
      case 'user':
        return _userPart;
      case 'assistant':
        if (displayKind == 'failed_turn') return RowRole.failure;
        if (displayKind == 'plugin_card') return RowRole.notice;
        // A stopped turn that wrote nothing leaves a hidden row.
        return isHidden && !wasInterrupted ? RowRole.nothing : RowRole.agent;
      case 'tool':
        return RowRole.toolResult;
      default:
        return RowRole.nothing;
    }
  }

  RowRole get _userPart {
    if (metadata.flag('model_only')) return RowRole.hiddenPrompt;
    switch (displayKind) {
      case 'hidden':
        return RowRole.hiddenPrompt;
      case 'steer':
        return RowRole.steering;
      case 'model_switch' || 'personality_switch':
        return RowRole.notice;
      case final kind when isRemark(kind):
        return RowRole.wakeUp;
      case 'internal_notification':
        return metadata.str('presentation') == 'notice' ||
                continuedSessionId != null
            ? RowRole.wakeUp
            : RowRole.user;
    }
    return displayKind == null && _machinery.hasMatch(storedText)
        ? RowRole.hiddenPrompt
        : RowRole.user;
  }

  /// The text as people are meant to see it, before files are taken out.
  String get storedText {
    final shown = raw.text('display_content') ?? metadata.text('display_text');
    if (shown != null) return shown;
    if (text.isEmpty && role == 'assistant') {
      return raw.strings('display_commentary').join('\n\n');
    }
    return text;
  }

  /// The turn that stored it. Only the gateway of this app says that. A summary
  /// can be made in the middle of a turn, but is no part of it.
  String? get turnId => part == RowRole.summary ? null : raw.text('turn_id');

  String? get storedReasoning => raw.text('display_reasoning') ?? reasoning;

  /// The names under which this message was sent, when several were joined.
  List<String> get submissionIds {
    final first = metadata.text('submission_id') ?? submissionId;
    return [
      ?first,
      for (final id in metadata.strings('submission_ids'))
        if (id != first) id,
    ];
  }

  /// The chat in which a message that was typed here is answered.
  String? get continuedSessionId => metadata.text('continued_session_id');

  /// Why the model never got this message, or is not to read it any more.
  String? get noticeOfRefusal => displayKind == 'content_refused'
      ? metadata.object('content_refused')?.str('notice') ?? ''
      : null;

  bool get wasInterrupted =>
      metadata.flag('interrupted') || finishReason == 'interrupted';

  /// It still belongs to the conversation, so the chat can go back to it.
  bool get isActive =>
      raw.boolean('active') != false &&
      raw.integer('active') != 0 &&
      !raw.flag('compacted') &&
      raw.integer('compacted') != 1;

  /// The model said nothing at all, which is stored as a word for that.
  bool get isEmptyAnswer =>
      role == 'assistant' && toolCalls.isEmpty && text.trim() == '(empty)';

  bool get isContentCut => raw.flag('content_truncated');
}
