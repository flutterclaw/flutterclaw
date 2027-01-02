import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/src/tools/addresses/noted_calls.dart';
import 'package:test/test.dart';

void main() {
  // What a call opened or wrote counts, however the model wrote it down.
  test('the arguments beside the name of a tool are its arguments', () {
    const path = {'path': 'a.txt', 'content': 'https://example.com/1'};
    for (final arguments in [
      '{"calls":[{"name":"write_file","path":"a.txt",'
          '"content":"https://example.com/1"}]}',
      '{"name":"write_file","arguments":{},"path":"a.txt",'
          '"content":"https://example.com/1"}',
      '{"calls":[{"name":"write_file","arguments":{"path":"a.txt",'
          '"content":"https://example.com/1"}}]}',
    ]) {
      final call = callsIn(
        ToolCallPart(id: 'c', name: 'tool_call', argumentsJson: arguments),
      ).single;
      expect(call.name, 'write_file');
      expect(call.arguments, path, reason: arguments);
    }
  });
}
