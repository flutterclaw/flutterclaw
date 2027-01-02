import 'package:fc_runtime/src/tools/policy/command_guard.dart';
import 'package:test/test.dart';

/// `fine`, `forbidden`, or what the user is asked about.
String verdictOf(String command) => switch (judgeCommand(command)) {
  CommandFine() => 'fine',
  CommandForbidden() => 'forbidden',
  CommandRisky(:final findings) => findings.map((f) => f.id).join(','),
};

/// One test for each command of [expected], with what [verdictOf] says to it.
void expectVerdicts(String name, Map<String, String> expected) =>
    group(name, () {
      for (final MapEntry(key: command, value: verdict) in expected.entries) {
        test(command.replaceAll('\n', '⏎'), () {
          expect(verdictOf(command), verdict);
        });
      }
    });
