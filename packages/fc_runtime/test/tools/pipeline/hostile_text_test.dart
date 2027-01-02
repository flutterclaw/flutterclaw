import 'dart:async';

import 'package:fc_runtime/src/tools/files/edit/replace_text.dart';
import 'package:fc_runtime/src/tools/files/syntax_check.dart';
import 'package:fc_runtime/src/tools/killable_work.dart';
import 'package:fc_runtime/src/tools/pipeline/arguments.dart';
import 'package:fc_runtime/src/tools/pipeline/untrusted.dart';
import 'package:fc_runtime/src/tools/policy/glob.dart';
import 'package:fc_runtime/src/tools/web/html_text.dart';

import '../support/tool_fixture.dart';

/// Far more than linear work needs on a busy machine, and far less than the
/// inputs here would take with a pattern that backtracks.
const Duration _quick = Duration(seconds: 8);

void main() {
  void takesNoTime(void Function() work) {
    final watch = Stopwatch()..start();
    work();
    expect(watch.elapsed, lessThan(_quick));
  }

  test('imitated markers are found in long runs of invisible text', () {
    takesNoTime(() {
      neutralizeMarkers('<untrusted${'\ufeff' * 50000}');
      neutralizeMarkers('<untrusted${' \u200b' * 50000}tool');
      neutralizeMarkers('<' * 50000);
    });
    expect(
      neutralizeMarkers('</untrusted\ufeff \u200b_tool\u200b_\ufeffresult>'),
      '</untrusted-tool-result>',
    );
  });

  test('replacing text ends for texts that repeat themselves', () {
    takesNoTime(() {
      replaceText('${'\n' * 100000}x', 'abc\ndef', 'ghi');
      final lines = List.filled(4000, 'a' * 300).join('\n');
      final outcome = replaceText(lines, '${'a' * 299}b\nccc', 'ghi');
      expect(outcome, isA<NotReplaced>());
    });
  });

  test('blank lines are no anchors for similar text', () {
    const content = '\nfirst = compute(a, b, c)\n\nsecond = 2\n';
    final outcome = replaceText(
      content,
      '\nfirst = compute(1 + 2 * 3)\n',
      'gone',
    );
    expect(outcome, isA<NotReplaced>());
  });

  group('a glob', () {
    test('matches the whole text in any case', () {
      expect(Glob('a*c').matches('ABC'), isTrue);
      expect(Glob('a?c').matches('abc'), isTrue);
      expect(Glob('a?c').matches('ac'), isFalse);
      expect(Glob('*').matches(''), isTrue);
      expect(Glob('*b*d').matches('abcbd'), isTrue);
      expect(Glob('*b*d').matches('abcbde'), isFalse);
      expect(Glob('a.c').matches('abc'), isFalse);
      expect(Glob('git *').matches('git push\nx'), isTrue);
    });

    test('does not backtrack', () {
      takesNoTime(() => Glob('${'*a' * 40}b').matches('a' * 50000));
    });
  });

  group('arguments', () {
    const integers = {
      'properties': {
        'n': {'type': 'integer'},
        'x': {'type': 'number'},
        'o': {'type': 'object'},
      },
    };

    test('that no JSON can hold are refused', () {
      expect(decodeArguments('{"n":1e999}').problem, contains('too large'));
      expect(
        checkArguments({'x': '1e999'}, integers).problem,
        contains('"x" must be a number'),
      );
    });

    test('that are nested without end are refused', () {
      final deep = '{"o":${'[' * 5000}${']' * 5000}}';
      expect(decodeArguments(deep).problem, contains('nested'));
      expect(checkArguments({'o': deep}, integers).problem, isNotNull);
    });
  });

  test('checking the syntax of a file ends', () async {
    Future<String?> check(String path, String text) =>
        syntaxProblem(path, text, cancel: CancelToken());
    final watch = Stopwatch()..start();
    expect(await check('a.yaml', '[' * 100000), isNull);
    expect(watch.elapsed, lessThan(_quick));
    expect(await check('a.json', '{"a":'), contains('syntax error'));
    expect(await check('a.yml', 'a: [1'), contains('syntax error'));
    expect(await check('a.txt', '{'), isNull);
  });

  group('a page', () {
    String markdown(String html) =>
        readPage((html: html, base: Uri.parse('https://example.com/')))
            .markdown;

    test('with long blank runs is read quickly', () {
      takesNoTime(() {
        markdown('<pre>a${' ' * 100000}b</pre>');
        markdown('<ul><li><pre>a${'\n' * 100000}b</pre></li></ul>');
      });
    });

    test('cannot pile up formatting', () {
      final open = [for (var i = 0; i < 2000; i++) '<b n$i>'].join();
      takesNoTime(() {
        final text = markdown('<p>$open${'<p>x' * 2000}');
        expect(text, startsWith('x\n\nx'));
      });
    });

    test('keeps ordinary formatting', () {
      expect(
        markdown('<p>a <b class=x>b</b> <code>c</code></p>'),
        'a **b** `c`',
      );
    });

    test('with very many empty links is read quickly', () {
      final links = [
        for (var i = 0; i < 8000; i++)
          '<a href="/$i" aria-label="Open $i"></a>',
      ].join();
      final heading = '<h2>${'word ' * 20000}</h2>';
      takesNoTime(() {
        expect(
          markdown('<div>$links$heading</div>'),
          contains('[Open 7999](https://example.com/7999)'),
        );
        markdown('<div>$links${'<h2>a</h2>' * 8000}</div>');
        markdown('${'<div class=related>' * 190}$links');
      });
    });

    test('with one very wide row stays small', () {
      final wide = '<tr>${'<td>a' * 3000}</tr>';
      final text = markdown('<table>$wide${'<tr><td>b</td></tr>' * 3000}');
      expect(text.length, lessThan(200000));
    });
  });

  group('work in an isolate', () {
    final cancel = CancelToken();

    test('returns its result', () async {
      expect(
        await runKillable(_double, 4, cancel: cancel, timeLimit: _quick),
        8,
      );
    });

    test('that fails says so', () {
      expect(
        runKillable(_fail, 4, cancel: cancel, timeLimit: _quick),
        throwsA(isA<IsolateWorkFailed>()),
      );
    });

    test('that never ends is killed at the time limit', () {
      expect(
        runKillable(
          _hang,
          40,
          cancel: cancel,
          timeLimit: const Duration(milliseconds: 40),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('that never ends is killed with the turn', () async {
      final token = CancelToken();
      final work = runKillable(_hang, 40, cancel: token, timeLimit: _quick);
      token.cancel('stop');
      await expectLater(work, throwsA(isA<CancelledException>()));
    });
  });
}

int _double(int value) => 2 * value;

int _fail(int value) => throw StateError('no');

/// A pattern that backtracks for longer than anybody waits.
int _hang(int size) => RegExp(r'^(a+)+$').allMatches('${'a' * size}b').length;
