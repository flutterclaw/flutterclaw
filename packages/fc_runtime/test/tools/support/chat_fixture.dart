import 'dart:convert';

import 'package:fc_runtime/src/engine/texts.dart';
import 'package:fc_runtime/src/store/message_store.dart'
    show MessageDraft, ToolEffect;

import 'tool_fixture.dart';

/// A conversation in which every message and call is stored, as the engine does
/// it, for what is decided from everything that was said.
final class Chat {
  Chat(this.fixture, {String? sessionId, this.by = Principal.owner})
    : sessionId = sessionId ?? fixture.session();

  final ToolFixture fixture;
  final String sessionId;
  final Principal by;

  int _turns = 0;
  int _calls = 0;

  int _add(MessageDraft draft) =>
      fixture.kernel.store.messages.append(sessionId, draft);

  DateTime get _now => fixture.kernel.now;

  /// What the user writes, with a [file] when they attach one. Begins a turn.
  int says(
    String text, {
    String? file,
    String source = 'notes.txt',
    bool isHidden = false,
  }) {
    _turns++;
    return _add(
      MessageDraft(
        role: 'user',
        at: _now,
        text: text,
        apiText: file == null
            ? null
            : '${wrapUntrusted(file, source: source)}\n\n$text',
        displayKind: isHidden ? DisplayKind.hidden : null,
      ),
    );
  }

  /// Runs a call and stores it with its result.
  Future<ToolResult> calls(String name, [JsonMap arguments = const {}]) =>
      callsWritten(name, jsonEncode(arguments));

  /// Like [calls], with the arguments as a model may write them.
  Future<ToolResult> callsWritten(String name, String arguments) async {
    final call = ToolCallPart(
      id: '$sessionId-call${++_calls}',
      name: name,
      argumentsJson: arguments,
    );
    _add(MessageDraft(role: 'assistant', at: _now, toolCalls: [call]));
    final found = fixture.tools.match(call, agent: fixture.agent, by: by);
    final result = found.match == null
        ? ToolResult.error(found.message, wasExecuted: false)
        : await fixture.tools.execute(
            found.match!,
            ToolContext(
              agentId: 'default',
              sessionId: sessionId,
              turnId: '$sessionId-turn$_turns',
              callId: call.id,
              principal: by,
              workspace: fixture.workspace,
              cancel: CancelToken.never,
            ),
          );
    _add(
      MessageDraft(
        role: 'tool',
        at: _now,
        text: result.text,
        toolCallId: call.id,
        toolName: found.match?.tool.name ?? name,
        isError: result.isError,
        effect: result.wasExecuted
            ? ToolEffect.executed
            : ToolEffect.notExecuted,
      ),
    );
    return result;
  }
}
