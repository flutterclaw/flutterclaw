/// Rows come with the beginning of a long output. The rest is a row of its own
/// that is read when somebody opens the step.
library;

import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import 'support/server.dart';

void main() {
  late Server server;
  ToolStep step() =>
      server.book.items.whereType<Work>().single.entries.single as ToolStep;

  /// A turn with one use of a tool, of which [text] is the beginning.
  void look(String text, {bool isCut = true}) {
    server = Server()
      ..userRow('Look', id: 'one')
      ..agentRow('', calls: ['a'])
      ..resultRow('a', text: text, isCut: isCut)
      ..agentRow('Done.');
    server.book.showEnd(server.rows, isStart: true, asOf: 0);
  }

  bool showWhole(String text) => server.book.outputs.show(
    step().id,
    HermesMessage.fromJson({
      ...server.rows[2].raw,
      'content': text,
      'content_truncated': false,
    }),
  );

  test('the row with the rest is known by the step', () {
    look('The beg');
    expect(server.book.outputs.rowOf(step().id), server.rows[2].rowId);
    expect(showWhole('The beginning and the end'), isTrue);
    expect(step().output, 'The beginning and the end');
    expect(step().isOutputCut, isFalse);
    expect(server.book.outputs.rowOf(step().id), isNull);

    // The next rows have only the beginning again.
    server.book.showEnd(server.rows, isStart: true, asOf: server.book.mark);
    expect(step().output, 'The beginning and the end');
  });

  test('a short output has no more', () {
    look('All of it', isCut: false);
    expect(server.book.outputs.rowOf(step().id), isNull);
  });

  test('a failure that only the end tells of is shown', () {
    look('{"output": "Compiling');
    expect(step().state, StepState.done);
    showWhole('{"output": "Compiling 12 files", "exit_code": 2}');
    expect(step().state, StepState.failed);
    server.book.showEnd(server.rows, isStart: true, asOf: server.book.mark);
    expect(step().state, StepState.failed);
  });
}
