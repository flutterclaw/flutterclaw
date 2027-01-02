import 'package:fc_runtime/src/tools/policy/command_guard.dart';
import 'package:test/test.dart';

import 'verdicts.dart';

/// A short command can mean a lot of text. The agents and the screens wait while
/// the guard reads one, so there is an end to it.
void main() {
  for (final MapEntry(key: name, value: command) in {
    'groups behind each other': 'a${' | { b; c; }' * 40} | sh',
    'groups that pass on what they read':
        'echo a${' | { cat; cat; }' * 40} | python3',
    'a variable that doubles each time':
        'a=xxxxxxxxxx; ${r'a=$a$a; ' * 60}echo \$a',
    'a long variable, often': "x='${'a' * 100000}'; ${r'echo $x; ' * 3000}",
    'many variables and many subshells':
        '${[for (var i = 0; i < 8000; i++) 'v$i=1\n'].join()}'
        '${'echo \$(a)\n' * 8000}',
    'many files that are read in': r'. $x;' * 50000,
    'many shells with the same text':
        "cat <<'E' | { ${'sh; ' * 3000}}\n${'a; ' * 60000}\nE",
    'many programs for find': 'find . ${'-exec a ' * 20000}',
    'many computers behind each other': '${'ssh h ' * 3000}ls',
  }.entries) {
    test('ends soon for $name', () {
      final watch = Stopwatch()..start();
      expect(judgeCommand(command), isNotNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
    });
  }

  expectVerdicts('the end is far from what people write', {
    'echo a${' | { cat; }' * 5} | sh': 'fine',
    r'x=a; for i in 1 2 3; do x="$x$x"; done; echo $x': 'fine',
    '${r'a="$a one more line of text";' * 400} echo done': 'fine',
    'ssh a ssh b ssh c uptime': 'upload,home-network',
    'ssh a ssh b ssh c rm -rf /srv/x': 'remote-change,upload,home-network',
    r'find . -exec chmod 755 {} + -exec rm {} \;': 'bulk-delete',
  });
}
