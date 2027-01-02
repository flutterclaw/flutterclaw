part of 'event.dart';

/// A turn began.
final class MessageStartEvent extends HermesEvent {
  MessageStartEvent._(JsonMap json)
    : turnId = json.text('turn_id'),
      userText = json.str('user_text') ?? json.str('text'),
      displayText = json.text('display_text'),
      submissionId = json.text('user_submission_id'),
      userRowId = json.integer('user_row_id'),
      attachmentRefs = json.strings('user_attachment_refs'),
      displayKind = json.text('display_kind'),
      isBatch = json.flag('user_prompt_batch');

  final String? turnId;

  /// The prompt being answered; null for turns the agent starts by itself.
  final String? userText;

  /// Shown instead of [userText] if present.
  final String? displayText;
  final String? submissionId;

  /// The row of the prompt. Only the phone's own gateway tells it.
  final int? userRowId;
  final List<String> attachmentRefs;
  final String? displayKind;
  final bool isBatch;
}

/// A piece of the answer.
final class MessageDeltaEvent extends HermesEvent {
  MessageDeltaEvent._(JsonMap json)
    : text = json.str('text'),
      turnId = json.text('turn_id'),
      segment = json.integer('segment'),
      offset = json.integer('offset');

  /// Null marks the end of a text segment before a tool call.
  final String? text;
  final String? turnId;

  /// The answer is made of segments separated by tool calls, counted from 0.
  final int? segment;

  /// Where [text] starts in its segment, in UTF-16 units. `SegmentAssembler`
  /// uses it to drop repeated text after a reconnect.
  final int? offset;
}

/// Text the agent wrote before calling a tool.
final class MessageInterimEvent extends HermesEvent {
  MessageInterimEvent._(JsonMap json)
    : text = json.requireStr('text'),
      alreadyStreamed = json.flag('already_streamed'),
      turnId = json.text('turn_id'),
      segment = json.integer('segment');

  final String text;

  /// The same text already came as deltas and must not be shown twice.
  final bool alreadyStreamed;
  final String? turnId;
  final int? segment;
}

/// How a turn ended.
enum TurnStatus { complete, error, interrupted }

/// A limit that ended a turn short of an answer.
enum TurnLimit {
  /// The model may not write more at once.
  tokens,

  /// The agent may not do more steps.
  steps,
}

/// A turn ended. Exactly one per turn, also for failed ones.
final class MessageCompleteEvent extends HermesEvent {
  MessageCompleteEvent._(JsonMap json)
    : text = _withoutFooter(
        json.str('text') ?? json.str('content') ?? '',
        json.text('runtime_footer'),
      ),
      runtimeFooter = json.text('runtime_footer'),
      model = json.object('answered')?.text('model'),
      standsInFor = json.object('answered')?.text('stands_in_for'),
      effort = json.object('answered')?.text('effort'),
      status = _status(json),
      outcome = json.text('outcome'),
      admissionId = json.text('admission_id'),
      reasoning = json.text('reasoning'),
      pictures = json.strings('pictures'),
      usage = switch (json.object('usage')) {
        null => null,
        final usage => HermesUsage.fromJson(usage),
      },
      warning = json.text('warning'),
      error = json.text('error'),
      failureReason = json.text('failure_reason'),
      errorSurface = switch (json.object('error_surface')) {
        null => null,
        final surface => HermesErrorSurface.fromJson(surface),
      },
      isPartial = json.flag('partial'),
      isPaused = json.flag('paused'),
      isSilent = json.flag('silent'),
      limit = switch (json.str('stop_reason')) {
        'max_tokens' => TurnLimit.tokens,
        'max_turn_requests' => TurnLimit.steps,
        _ => null,
      },
      continuedSessionId = json.text('continued_session_id'),
      wasPreviewed = json.boolean('response_previewed'),
      wasReused = json.boolean('response_reused'),
      userRowId = json.object('persisted_turn')?.integer('user_row_id'),
      assistantRowId = json
          .object('persisted_turn')
          ?.integer('final_assistant_row_id'),
      submissionId = json.object('persisted_turn')?.text('submission_id');

  /// The complete answer. Authoritative over what was streamed.
  final String text;

  /// A line about the turn below the answer, such as `model · 5% · ~`, when the
  /// server is set to add one. The stored row has it beside its text as well.
  final String? runtimeFooter;

  /// Ours: who answered, why it was not the usual model and how hard it
  /// thought, when that was not as usual.
  final String? model;
  final String? standsInFor;
  final String? effort;
  final TurnStatus status;
  final String? outcome;
  final String? admissionId;
  final String? reasoning;

  /// Ours: the pictures from the web in [text] that can be loaded without asking.
  final List<String> pictures;
  final HermesUsage? usage;
  final String? warning;
  final String? error;
  final String? failureReason;
  final HermesErrorSurface? errorSurface;
  final bool isPartial;
  final bool isPaused;

  /// The agent was woken and chose not to say anything. The machine hides what
  /// it stored of that, so nobody is told and the thought goes.
  final bool isSilent;

  /// What ended the turn short of an answer. Null when nothing did, and from
  /// servers that do not say it.
  final TurnLimit? limit;

  /// The chat in which the message is answered instead. A reply to what a
  /// routine has written goes on in a new one.
  final String? continuedSessionId;

  /// Whether [text] was shown already, as a message between two tools. Servers
  /// leave it out when it was not, and older ones always do.
  final bool? wasPreviewed;

  /// Whether the model ended without an answer and [text] repeats what it had
  /// said before. Left out like [wasPreviewed].
  final bool? wasReused;

  /// Rows of the stored transcript, if the turn was saved.
  final int? userRowId;
  final int? assistantRowId;
  final String? submissionId;

  /// On the wire the text ends with the footer, for clients that do not know it.
  static String _withoutFooter(String text, String? footer) =>
      footer != null && text.endsWith(footer)
      ? text.substring(0, text.length - footer.length).trimRight()
      : text;

  /// Older servers say it in `status`, the canonical protocol in `outcome`.
  static TurnStatus _status(JsonMap json) => switch (json.str('status')) {
    'complete' => TurnStatus.complete,
    'error' => TurnStatus.error,
    'interrupted' => TurnStatus.interrupted,
    _ => switch (json.str('outcome')) {
      'completed' => TurnStatus.complete,
      'interrupted' || 'cancelled' => TurnStatus.interrupted,
      'failed' || 'error' => TurnStatus.error,
      _ =>
        json.object('error_surface') != null || json.text('error') != null
            ? TurnStatus.error
            : TurnStatus.complete,
    },
  };
}

/// A stored message is not what it was. Only gateways of FlutterClaw tell, when
/// the words of a voice note were written down.
final class MessageUpdatedEvent extends HermesEvent {
  const MessageUpdatedEvent(this.messageId);

  final int? messageId;
}

/// Emoji reactions on a stored message changed.
final class MessageReactionEvent extends HermesEvent {
  MessageReactionEvent._(JsonMap json)
    : rowId = json.requireInt('row_id'),
      reactions = [
        for (final item in json.objects('reactions'))
          (emoji: item.str('emoji') ?? '', author: item.str('author') ?? ''),
      ];

  final int rowId;
  final List<({String emoji, String author})> reactions;
}

/// A transient reaction, such as hearts after a compliment.
final class ReactionEvent extends HermesEvent {
  const ReactionEvent(this.kind);

  final String kind;
}

/// The model began to think. What it thinks can come much later, or never.
final class ReasoningStartedEvent extends HermesEvent {
  const ReasoningStartedEvent();
}

/// The model has answered, and the machine only tidies up. The turn still ends
/// with a [MessageCompleteEvent].
final class TurnFinishingEvent extends HermesEvent {
  const TurnFinishingEvent();
}

/// A piece of the model's reasoning.
final class ReasoningDeltaEvent extends HermesEvent {
  const ReasoningDeltaEvent(this.text);

  final String text;
}

/// The complete reasoning of a step, from providers that do not stream it.
final class ReasoningAvailableEvent extends HermesEvent {
  const ReasoningAvailableEvent(this.text);

  final String text;
}

/// The status line while the model works. Each one replaces the last, and an
/// empty text removes the line.
final class ThinkingEvent extends HermesEvent {
  const ThinkingEvent(this.text);

  final String text;
}

/// A retry, a fallback or another note about the running turn.
final class StatusUpdateEvent extends HermesEvent {
  const StatusUpdateEvent({
    required this.kind,
    required this.text,
    this.waitsFor,
    this.retryAt,
  });

  final String kind;
  final String text;

  /// `provider`, `limit`, `network` or `phone`. Only our own gateway says it.
  final String? waitsFor;

  /// When it is tried again. Only from our own gateway, too.
  final DateTime? retryAt;
}

/// The agent calls the model again within the same turn.
final class AgentStepEvent extends HermesEvent {
  const AgentStepEvent(this.iteration);

  /// Counted from 1.
  final int iteration;
}

/// A line the agent program printed.
final class AgentPrintEvent extends HermesEvent {
  const AgentPrintEvent(this.text);

  final String text;
}

/// A problem outside a turn, or before one could start.
final class TurnErrorEvent extends HermesEvent {
  TurnErrorEvent._(JsonMap json)
    : message = json.requireStr('message'),
      code = json.text('code'),
      surface = switch (json.object('error_surface')) {
        null => null,
        final surface => HermesErrorSurface.fromJson(surface),
      };

  final String message;
  final String? code;
  final HermesErrorSurface? surface;
}

/// Information for the user that is not part of the conversation.
final class NoticeEvent extends HermesEvent {
  const NoticeEvent(this.message);

  final String message;
}

/// The result of a review the agent ran on its own work.
final class ReviewSummaryEvent extends HermesEvent {
  const ReviewSummaryEvent(this.text);

  final String text;
}

/// A card a server plugin adds to the conversation.
final class PluginCardEvent extends HermesEvent {
  PluginCardEvent._(JsonMap json)
    : pluginId = json.requireStr('plugin_id'),
      cardId = json.requireStr('card_id'),
      text = json.str('text') ?? '',
      directive = json.object('directive')?.text('name'),
      attributes = json.object('directive')?.stringMap('attrs') ?? const {};

  final String pluginId;

  /// A second card with the same id replaces the first.
  final String cardId;
  final String text;
  final String? directive;
  final Map<String, String> attributes;
}
