import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/phone_tool.dart';
import 'package:fc_phone/src/tools/phone_tools.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

/// Tools on a fake phone, called by turns of conversations.
final class ToolKit {
  ToolKit(
    List<PhoneTool> made, {
    FakePhone? phone,
    PhrasesNow phrases = inEnglish,
  }) : phone = phone ?? FakePhone(),
       workspace = Directory.systemTemp.createTempSync('fc_tools_') {
    tools = PhoneTools(
      this.phone,
      tools: made,
      clock: this.phone.time,
      agentName: (_) => 'Ada',
      phrases: phrases,
    );
    addTearDown(() async {
      await tools.close();
      this.phone.dispose();
      workspace.deleteSync(recursive: true);
    });
  }

  final FakePhone phone;
  final Directory workspace;
  late final PhoneTools tools;

  Future<ToolResult> call(
    String name,
    JsonMap arguments, {
    String session = 's1',
    String? turn = 't1',
    String? id,
    Principal by = Principal.owner,
    CancelToken? cancel,
  }) => tools.run(_callOf(name, arguments, session, turn, id, by, cancel));

  Future<ToolActionSummary> card(
    String name,
    JsonMap arguments, {
    String? id,
  }) => tools.describe(
    _callOf(name, arguments, 's1', 't1', id, Principal.owner, null),
  );

  HostToolCall _callOf(
    String name,
    JsonMap arguments,
    String session,
    String? turn,
    String? id,
    Principal by,
    CancelToken? cancel,
  ) => HostToolCall(
    name: name,
    arguments: arguments,
    context: ToolContext(
      agentId: 'main',
      sessionId: session,
      turnId: turn,
      callId: id,
      principal: by,
      workspace: workspace.path,
      cancel: cancel ?? CancelToken(),
    ),
  );

  Future<String> ok(String name, JsonMap arguments, {String? id}) async {
    final result = await call(name, arguments, id: id);
    expect(result.isError, isFalse, reason: result.text);
    return result.text;
  }

  Future<String> refused(String name, JsonMap arguments) async {
    final result = await call(name, arguments);
    expect(result.isError, isTrue, reason: result.text);
    return result.text;
  }
}
