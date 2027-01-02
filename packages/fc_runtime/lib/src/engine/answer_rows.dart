import 'package:fc_llm/fc_llm.dart';

import '../api/tool.dart';
import '../store/message_store.dart';
import '../store/stored_replay.dart';
import 'empty_answers.dart';
import 'model_call.dart';
import 'parts.dart';
import 'silence.dart';
import 'texts.dart';
import 'turn.dart';

/// Stores what a model call left behind and tells the clients.
///
/// Every method makes one transaction, with the tokens the call cost in it, and
/// emits its events after that.
final class AnswerRows {
  AnswerRows(this._turn);

  final Turn _turn;

  void _transact(void Function() body) => _turn.kernel.store.transaction(body);

  /// Text of the call for people. The word for "nothing to say" is not for them.
  static String visibleTextOf(CallResult result) =>
      readSilence(result.text, SilenceRule.exact).isSilent ? '' : result.text;

  /// The same as the model wrote it.
  static String _cameFrom(CallResult result) =>
      result.text == silentReply ? '' : result.came;

  static String? _orNull(String text) => text.isEmpty ? null : text;

  /// The current segment as a row that people see. The model gets only the last
  /// piece of it, because it has read the others in rows of their own.
  MessageDraft _segment(
    CallResult result, {
    String? finish,
    List<ToolCallPart> calls = const [],
    StoredReplay? replay,
    String? displayKind,
  }) {
    final text = visibleTextOf(result);
    final answer = result is CallDone ? result.answer : null;
    return MessageDraft(
      role: 'assistant',
      at: _turn.kernel.now,
      text: _turn.shown + text,
      apiText: _turn.shown.isEmpty ? null : _cameFrom(result),
      toolCalls: calls,
      reasoning: _orNull(_turn.shownReasoning + result.reasoning),
      replay: replay,
      finish: finish ?? answer?.finish.name,
      model: answer?.model,
      usage: answer?.usage,
      displayKind: displayKind,
      turnId: _turn.turnId,
    );
  }

  /// Stores a piece of an answer and asks for the rest. The reader sees one text
  /// that goes on, so nothing of this is visible.
  void addPiece(CallResult result, String nudge) {
    final turn = _turn;
    final answer = result is CallDone ? result.answer : null;
    late final int id;
    _transact(() {
      id = turn.append(
        MessageDraft(
          role: 'assistant',
          at: turn.kernel.now,
          text: result.text,
          apiText: result.came == result.text ? null : result.came,
          reasoning: _orNull(result.reasoning),
          replay: answer == null
              ? null
              : StoredReplay.of(answer.message, text: result.came),
          finish: answer?.finish.name ?? 'interrupted',
          model: answer?.model,
          usage: answer?.usage,
          displayKind: DisplayKind.hidden,
          turnId: turn.turnId,
        ),
      );
      turn.appendNudge(nudge);
      if (answer != null) turn.book(answer);
    });
    turn
      ..shown += result.text
      ..shownReasoning += result.reasoning
      ..fragmentId = id
      ..fragmentText = result.came
      ..wasCut = answer == null;
    if (answer != null) turn.announceUsage(answer, isStored: false);
  }

  /// Keeps the start of an answer that does not go on, for people only, because
  /// the user turned away from it or the provider stopped it. Hands over what
  /// the user wrote meanwhile.
  void setAside(CallResult result) {
    final turn = _turn;
    final text = turn.shown + result.text;
    final hasText = text.trim().isNotEmpty;
    late final List<int> notes;
    _transact(() {
      if (hasText) {
        turn.append(
          _segment(
            result,
            finish: 'interrupted',
            displayKind: DisplayKind.redirected,
          ),
        );
      }
      notes = turn.storeNotes();
    });
    if (hasText) {
      turn.segmentStored();
      turn.feed.sealed(text);
    } else {
      turn
        ..shown = text
        ..shownReasoning += result.reasoning;
    }
    notes.forEach(turn.feed.messageRevised);
  }

  /// Stores an answer that asks for tools. Returns the calls, each with an id of
  /// its own.
  List<ToolCallPart> addCalls(CallDone result, List<ToolCallPart> original) {
    final calls = _withIds(original);
    _transact(() {
      _turn.append(
        _segment(
          result,
          calls: calls,
          replay: identical(calls, original)
              ? StoredReplay.of(
                  result.answer.message,
                  text: _cameFrom(result),
                  calls: calls,
                )
              : null,
        ),
      );
      _turn.book(result.answer);
    });
    _announceSegment(result);
    return calls;
  }

  /// Stores calls whose arguments cannot be read, with results that say so. They
  /// get empty arguments: a provider would refuse the whole history otherwise.
  void addUnreadableCalls(
    CallDone result,
    List<ToolCallPart> original, {
    required bool Function(ToolCallPart call) isReadable,
  }) {
    final turn = _turn;
    final calls = _withIds([
      for (final call in original)
        ToolCallPart(
          id: call.id,
          name: call.name,
          argumentsJson: isReadable(call) ? call.argumentsJson : '{}',
        ),
    ]);
    final refused = <(ToolCallPart, ToolResult, int)>[];
    _transact(() {
      turn
        ..append(_segment(result, calls: calls))
        ..book(result.answer);
      for (final (index, call) in calls.indexed) {
        final answer = ToolResult.error(
          isReadable(original[index])
              ? ToolNote.skipped(call.name, ToolNote.badNeighbour)
              : ToolNote.invalidArguments,
          wasExecuted: false,
        );
        final id = turn.append(
          MessageDraft(
            role: 'tool',
            at: turn.kernel.now,
            text: answer.text,
            toolCallId: call.id,
            toolName: call.name,
            isError: true,
            effect: ToolEffect.notExecuted,
            turnId: turn.turnId,
          ),
        );
        refused.add((call, answer, id));
      }
    });
    _announceSegment(result);
    for (final (call, answer, id) in refused) {
      turn.feed.toolSkipped(
        callId: call.id,
        toolName: call.name,
        summary: call.name,
        result: answer,
        messageId: id,
      );
    }
  }

  /// Stores the text, if there is any, as a segment of its own and sends a
  /// reminder.
  void closeAndAsk(CallDone result, String nudge) {
    final turn = _turn;
    final text = turn.shown + visibleTextOf(result);
    final hasText = text.trim().isNotEmpty;
    _transact(() {
      if (hasText) turn.append(_segment(result));
      turn
        ..appendNudge(nudge)
        ..book(result.answer);
    });
    if (hasText) {
      _announceSegment(result);
    } else {
      turn
        ..shown = text
        ..shownReasoning += result.reasoning
        ..announceUsage(result.answer, isStored: false);
    }
  }

  /// Books a call that left nothing to store. What was shown of it stays.
  void bookOnly(CallDone result) {
    _transact(() => _turn.book(result.answer));
    _turn
      ..shown += visibleTextOf(result)
      ..shownReasoning += result.reasoning
      ..announceUsage(result.answer, isStored: false);
  }

  void _announceSegment(CallDone result) {
    final text = _turn.shown + visibleTextOf(result);
    final hasReasoning =
        _turn.shownReasoning.isNotEmpty || result.reasoning.isNotEmpty;
    _turn.segmentStored();
    // Reasoning alone makes a segment too: it is over, and what comes next is a
    // new thought.
    if (text.isNotEmpty || hasReasoning) {
      final calls = result.answer.message.parts.whereType<ToolCallPart>();
      _turn.feed.sealed(
        text,
        isBeforeChores:
            calls.isNotEmpty &&
            calls.every((call) => EmptyAnswers.chores.contains(call.name)),
      );
    }
    _turn.announceUsage(result.answer, isStored: true);
  }

  /// Gives every call an id of its own, which some providers do not.
  List<ToolCallPart> _withIds(List<ToolCallPart> calls) {
    final ids = {
      for (final call in calls)
        if (call.id.trim().isNotEmpty) call.id,
    };
    if (ids.length == calls.length) return calls;
    final used = <String>{};
    return [
      for (final call in calls)
        call.id.trim().isNotEmpty && used.add(call.id)
            ? call
            : ToolCallPart(
                id: 'call_${_turn.kernel.randomId(24)}',
                name: call.name,
                argumentsJson: call.argumentsJson,
              ),
    ];
  }
}
