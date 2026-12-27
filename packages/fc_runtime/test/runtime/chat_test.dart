import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  test('answers a message with the help of tools', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model
      ..callsAll([
        ('write_file', {'path': 'plan.md', 'content': 'Buy milk\n'}),
        ('read_file', {'path': 'plan.md'}),
      ], first: 'One moment. ')
      ..calls('memory', {
        'target': 'memory',
        'operations': [
          {'action': 'add', 'content': 'Plans are kept in plan.md'},
        ],
      })
      ..says('The plan says: buy milk.');

    final end = await phone.ask('Write my plan down');
    expect(end.status, TurnStatus.complete);
    expect(end.text, contains('The plan says: buy milk.'));
    final agent = phone.runtime.agents.defaultAgent;
    expect(File('${agent.workspace}/plan.md').readAsStringSync(), 'Buy milk\n');
    expect(phone.runtime.memory.entries(agent.id, AgentDocument.memory), [
      'Plans are kept in plan.md',
    ]);
    expect(phone.model.requests, hasLength(3));
  });

  test('of calls made as one, none begins when that cannot be '
      'stored', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    // After a crash nobody would know that they had run.
    kernelOf(phone.runtime).store.execute(
      'CREATE TRIGGER full BEFORE INSERT ON tool_starts '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    phone.model
      ..calls('tool_call', {
        'calls': [
          for (final name in const ['a.md', 'b.md'])
            {
              'name': 'write_file',
              'arguments': {'path': name, 'content': 'text'},
            },
        ],
      })
      ..says('That did not work.');

    final end = await phone.ask('Write two files');
    expect(end.text, 'That did not work.');
    final workspace = phone.runtime.agents.defaultAgent.workspace;
    expect(File('$workspace/a.md').existsSync(), isFalse);
    expect(File('$workspace/b.md').existsSync(), isFalse);
  });
}
