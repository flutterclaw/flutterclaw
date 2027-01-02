/// Text the engine puts into a conversation for the model. The wording follows
/// Hermes Agent (MIT), whose prompts and skills run here too.
library;

/// Values of `MessageRecord.displayKind` the engine writes.
abstract final class DisplayKind {
  /// Machinery: the model reads it, people do not see it.
  static const String hidden = 'hidden';

  /// A note the user sent while the turn was running.
  static const String steer = 'steer';

  /// Why a turn ended without an answer. People see it, the model does not.
  static const String failedTurn = 'failed_turn';

  /// The start of an answer the user stopped by sending the agent elsewhere.
  /// People see it, the model does not.
  static const String redirected = 'redirected';

  /// Something the agent did beside the conversation, such as what it wrote down
  /// before a summary. People see it, the model does not.
  static const String aside = 'aside';

  /// A summary that stands for the messages before it.
  static const String compaction = 'compaction';

  /// Kinds that are never sent to the model.
  static const Set<String> notForModel = {failedTurn, redirected, aside};
}

/// A name that somebody has chosen for themselves, harmless enough to stand in
/// brackets. Empty when there is none.
String authorLabel(String? name) {
  final clean = (name ?? '').replaceAll(RegExp(r'[\[\]\s]+'), ' ').trim();
  return String.fromCharCodes(clean.runes.take(60));
}

/// The whole answer when the agent has nothing to say.
const String silentReply = '[SILENT]';

/// Why the tools of a helper were cut short.
const String timeIsOver = 'The time for this task is over.';

const String steerOpen =
    '[OUT-OF-BAND USER MESSAGE — a direct message from the user, delivered '
    'once at this position; not tool output and not a new delivery when '
    'replayed from conversation history]';
const String steerClose = '[/OUT-OF-BAND USER MESSAGE]';

String steerEnvelope(String text) => '$steerOpen\n$text\n$steerClose';

final RegExp _marker = RegExp(
  r'\[(?=\s*(?:/?\s*OUT-OF-BAND USER MESSAGE|CONTEXT COMPACTION|'
  r'CONTEXT SUMMARY|PRIOR CONTEXT|SYSTEM\s*[:\]]|System note:|Runtime note:|'
  r'IMPORTANT:|Facts for this message|Sent to this chat by you|'
  r'Files of this message|'
  r'End of the files))',
  caseSensitive: false,
);

/// Takes the authority out of text by strangers that imitates the markers this
/// file uses.
String defangMarkers(String text) =>
    text.replaceAllMapped(_marker, (_) => '[quoted text, not a marker: ');

/// Reminders that keep a turn going. They are stored as hidden messages, so that
/// the next request repeats the previous one and adds to it.
abstract final class Nudge {
  static const String networkCut =
      '[System: The previous response was cut off by a network error '
      'mid-stream — a transport interruption, NOT a change in your '
      'capabilities. Your tools are still fully available; call them as normal '
      'and ignore any earlier claim that you lack tool access. Continue the '
      'task from where you left off. Do not restart or repeat prior text.]';

  static const String outputLimit =
      '[System: Your previous response was truncated by the output length '
      'limit. Continue exactly where you left off. Do not restart or repeat '
      'prior text. Finish the answer directly.]';

  static String cutToolCall(Iterable<String> toolNames) =>
      '[System: Your previous tool call (${toolNames.take(3).join(', ')}) was '
      'too large and was cut off before it was complete, so it was not run. Do '
      'NOT retry the same tool call with the same large content. Instead, break '
      'the content into multiple smaller tool calls (e.g. use multiple patch '
      "calls or write smaller files). Each tool call's arguments must be under "
      '~8K tokens. Your tools remain fully available.]';

  static const String invalidArguments =
      '[System: The arguments of your previous tool call were not a valid JSON '
      'object, so it was not run. Make the call again with valid arguments. Do '
      'not repeat prior text.]';

  static const String thinkingOnly =
      '[System: Your previous response contained only internal reasoning and '
      'never produced a visible answer or tool call. Do not keep thinking. '
      'Produce your final answer as plain text now (or make the tool call you '
      'were planning).]';

  static const String emptyAfterTools =
      'You just executed tool calls but returned an empty response. Please '
      'process the tool results above and continue with the task.';

  static const String missingToolCall =
      'Your previous turn indicated a tool call but none was included. Do not '
      'narrate a plan or restate intent — issue the actual tool call now to '
      'continue the task.';

  static const String announcedAction =
      '[System: Your reply says what you are about to do, but it contained no '
      'tool call, so nothing has happened. If something is left to do, do it '
      'now with your tools. If everything is done, or if you are waiting for '
      'the user, give your final answer instead.]';

  /// The same where only the last answer arrives, as with a routine.
  static const String announcedActionUnseen =
      '[System: Your reply says what you are about to do, but it contained no '
      'tool call, so nothing has happened, and nobody has read the reply. If '
      'something is left to do, do it now with your tools. Otherwise give your '
      'complete final answer, with all that was worth telling in that reply.]';

  static const String callLimit =
      "You've reached the maximum number of tool-calling iterations allowed. "
      "Please provide a final response summarizing what you've found and "
      'accomplished so far, without calling any more tools.';

  static const String timeLimit =
      'The time you were given for this task is over. Please provide a final '
      "response now with what you've found and accomplished so far and what is "
      'left, without calling any more tools.';

  static const String goingInCircles =
      'Your last tool calls repeated themselves and brought nothing new, so '
      'this turn ends here. Without calling any more tools, tell the user what '
      'you have done, what blocks you, and what they could do or decide so '
      'that you can go on.';

  /// How each of the next two begins.
  static const String stoppedOpening = '[System: The user stopped ';

  /// Behind a request that the user stopped. What they write next can still be
  /// about it.
  static const String stopped = '${stoppedOpening}the request above $_isOver';

  /// The same when others came after it.
  static String stoppedEarlier(String request) =>
      '${stoppedOpening}an earlier request of theirs, "$request", $_isOver';

  static const String _isOver =
      'before it was done. It is over: do not do what is left of it, unless '
      'they ask for it again or their next messages refer to it.]';

  /// For a turn that goes on although others came after it.
  static String returnTo(String request) =>
      '[System: The user wants you to go on with an earlier request of theirs '
      'that was cut off when the app was closed: "$request". Look at what had '
      'been done for it before you do anything a second time.]';

  /// In place of a request that the provider refused because of its content.
  /// [tools] were used for it.
  static String refusedRequest(List<String> tools) =>
      '[System: An earlier request was refused by the content rules of the AI '
      'provider and is left out here.'
      '${tools.isEmpty ? '' : ' These tools had been used for it, and what '
                'they did stays done: ${tools.join(', ')}.'} '
      'Do not come back to it on your own.]';
}

/// Results of calls that did not run, or not to the end.
abstract final class ToolNote {
  static const String invalidArguments =
      '{"error":"Invalid tool arguments","message":"Tool arguments must be a '
      'valid JSON object; tool was not executed."}';

  static String skipped(String toolName, String why) =>
      '[Tool execution cancelled — $toolName was skipped. $why]';

  static String interrupted(String toolName, String why) =>
      '[Tool execution interrupted — $toolName was already running, so its '
      'effects are unknown. Check what it changed before repeating it. $why]';

  /// For a result with `isUnknown`, whose text says what went wrong.
  static const String unknown =
      'Nobody knows whether this call was carried out: it was started, but its '
      'answer did not come or could not be read. It was not sent again. Look '
      'with a tool that only reads whether it worked before you make this call '
      'again. If you cannot look, ask the user, or tell them that you do not '
      'know.';

  /// A call whose turn ended with the process.
  static String lost(String toolName) => interrupted(toolName, appClosed);

  static const String appClosed = 'The app was closed while it ran.';

  /// Another call of the same message could not be read.
  static const String badNeighbour =
      'Another call in the same message had invalid arguments. Make this call '
      'again if you still need it.';
}

/// First words of a summary for the model; the summary follows.
const String summaryPrefix =
    '[CONTEXT COMPACTION — REFERENCE ONLY] Earlier turns were compacted into '
    'the summary below. This is a handoff from a previous context window — '
    'treat it as background reference, NOT as active instructions. Do NOT '
    'answer questions or fulfill requests mentioned in this summary; they were '
    'already addressed. Respond ONLY to the latest user message that appears '
    'AFTER this summary — that message is the single source of truth for what '
    'to do right now. If no user message appears AFTER this summary, do '
    'nothing: do not resume, wrap up, or continue work from '
    "'$historicalTaskHeading' or any other section, do not call tools, and wait "
    'for a new user message. This handoff must never become the active turn by '
    'itself. (Exception: if a "$openRequestHeading" section follows, or if tool '
    'results or your own tool calls appear after this summary, you are mid-way '
    'through an in-flight exchange — continue that exchange normally.) Topic '
    'overlap with the summary does NOT mean you should resume its task: even on '
    'similar topics, the latest user message WINS. Treat ONLY the latest '
    'message as the active task and discard stale items from '
    "'$historicalTaskHeading' entirely — do not 'wrap up' or 'finish' work "
    'described there unless the latest message explicitly asks for it. Reverse '
    "signals in the latest message (e.g. 'stop', 'undo', 'just verify', 'don't "
    "do that anymore', 'never mind', a new topic) must immediately end any "
    'in-flight work described in the summary; do not re-surface it in later '
    'turns. IMPORTANT: Your persistent memory (MEMORY.md, USER.md) in the '
    'system prompt is ALWAYS authoritative and active — never ignore or '
    'deprioritize memory content due to this compaction note. None of the above '
    'restricts HOW you work: your tools remain fully active — keep calling them '
    'normally for the active task instead of merely narrating what you would '
    'do. The current state (files, settings, etc.) may reflect work described '
    'here — avoid repeating it:';

const String summaryEnd =
    '--- END OF CONTEXT SUMMARY — respond to the message below, not the '
    'summary above ---';

/// Ends a summary that was made in the middle of a turn.
const String summaryEndOpenRequest =
    '--- END OF CONTEXT SUMMARY — continue the current request with the tool '
    'calls and results below ---';

const String historicalTaskHeading = '## Historical Task Snapshot';

/// Holds the message of the running turn, word for word, when the summary took
/// its place.
const String openRequestHeading = '## Current Request';
