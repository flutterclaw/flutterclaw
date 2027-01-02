import 'dart:convert';
import 'dart:io';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

/// The smallest PNG.
final List<int> png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  Future<ToolResult> call(String name, JsonMap arguments) =>
      fixture.call(name, arguments, here);

  /// Expects a refusal that changed nothing.
  Future<void> fails(String name, JsonMap arguments, String text) async {
    final result = await call(name, arguments);
    expect(result.isError, isTrue, reason: result.text);
    expect(result.text, contains(text));
  }

  group('read_file', () {
    test('numbers lines and pages through long files', () async {
      fixture.put(
        'a.txt',
        [for (var i = 1; i <= 50; i++) 'line $i'].join('\n'),
      );
      final all = await call('read_file', {'path': 'a.txt'});
      expect(all.text, startsWith('1|line 1\n2|line 2'));
      expect(all.text, endsWith('50|line 50'));
      expect(all.summary, 'a.txt, lines: 50');
      final part = await call('read_file', {
        'path': 'a.txt',
        'offset': 10,
        'limit': 2,
      });
      expect(part.text, startsWith('10|line 10\n11|line 11\n'));
      expect(part.text, contains('offset=12'));
      final end = await call('read_file', {'path': 'a.txt', 'offset': -2});
      expect(end.text, startsWith('49|line 49\n50|line 50'));
      await fails('read_file', {
        'path': 'a.txt',
        'offset': 99,
      }, 'only 50 lines');
    });

    test('lists a directory', () async {
      fixture
        ..put('b.txt', 'hello')
        ..put('sub/c.txt', '');
      final result = await call('read_file', {'path': '.'});
      expect(result.text, mentions(['2 entries', 'sub/', 'b.txt (5 bytes)']));
    });

    test('shows an image as a picture', () async {
      fixture.file('p.png').writeAsBytesSync(png);
      final result = await call('read_file', {'path': 'p.png'});
      expect(result.isError, isFalse);
      expect(result.media.single.mimeType, 'image/png');
      // The bytes are stored as a file and never become text.
      expect(result.text.length, lessThan(100));
    });

    test('refuses other binary files, large ones and paths outside', () async {
      fixture.file('x.bin').writeAsBytesSync([0, 1, 2, 3, 0, 255]);
      await fails('read_file', {'path': 'x.bin'}, 'not a text file');
      fixture.file('x.pdf').writeAsStringSync('%PDF-1.7 text');
      await fails('read_file', {'path': 'x.pdf'}, 'the tool `pdf`');
      fixture.file('huge').openSync(mode: FileMode.write)
        ..truncateSync(30 * 1024 * 1024)
        ..closeSync();
      await fails('read_file', {'path': 'huge'}, 'too large');
      await fails('read_file', {'path': '../home/x'}, 'outside the workspace');
      await fails('read_file', {
        'path': '/etc/passwd',
      }, 'outside the workspace');
    });

    test('suggests names when a file does not exist', () async {
      fixture.put('notes/ideas.md', 'x');
      await fails('read_file', {'path': 'notes/idea.md'}, 'notes/ideas.md');
    });

    test('shortens very long lines', () async {
      fixture.put('min.js', 'x' * 9000);
      final result = await call('read_file', {'path': 'min.js'});
      expect(result.text.length, lessThan(2200));
      expect(result.text, contains('7000 more characters'));
    });
  });

  group('write_file', () {
    test('creates a file and its directories', () async {
      final result = await call('write_file', {
        'path': 'new/dir/a.md',
        'content': '# Hi\n',
      });
      expect(result.isError, isFalse);
      expect(fixture.file('new/dir/a.md').readAsStringSync(), '# Hi\n');
      expect(result.data['created'], true);
    });

    test('replaces a file only after it was read and while it is the '
        'same', () async {
      fixture.put('a.txt', 'one\ntwo\n');
      const write = {'path': 'a.txt', 'content': 'three\n'};
      await fails('write_file', write, 'have not read all of it');
      await call('read_file', {'path': 'a.txt', 'limit': 1});
      await fails('write_file', write, 'have not read all of it');
      await call('read_file', {'path': 'a.txt', 'offset': 2});
      fixture.put('a.txt', 'changed by the user\n');
      await fails('write_file', write, 'changed since you read it');
      expect(fixture.file('a.txt').readAsStringSync(), 'changed by the user\n');
      await call('read_file', {'path': 'a.txt'});
      final result = await call('write_file', write);
      expect(result.data['diff'], contains('+three'));
      // What the model wrote itself it knows.
      final again = await call('write_file', {...write, 'content': 'four\n'});
      expect(again.isError, isFalse);
    });

    test('adds to the end without reading, as for a log', () async {
      const log = {'path': 'log.csv', 'append': true};
      final first = await call('write_file', {...log, 'content': 'mon,1'});
      expect(first.data['created'], true);
      final second = await call('write_file', {...log, 'content': 'tue,2\n'});
      expect(second.isError, isFalse, reason: second.text);
      await call('write_file', {...log, 'content': 'wed,3\n'});
      final file = fixture.file('log.csv');
      expect(file.readAsStringSync(), 'mon,1\ntue,2\nwed,3\n');

      // The line breaks of the file, and what others wrote, stay.
      file.writeAsStringSync('mon,1\r\nthu,4\r\n');
      final added = await call('write_file', {...log, 'content': 'fri,5\n'});
      expect(added.data['diff'], contains('+fri,5'));
      expect(file.readAsStringSync(), 'mon,1\r\nthu,4\r\nfri,5\r\n');
      // Adding is not reading: what others wrote is still unknown.
      await fails('write_file', {
        'path': 'log.csv',
        'content': 'x',
      }, 'changed since you read it');

      fixture.file('x.bin').writeAsBytesSync([0, 1, 255]);
      await fails('write_file', {
        ...log,
        'path': 'x.bin',
        'content': 'x',
      }, 'not a UTF-8 text file');
    });

    test('marks a table of Excel that was not UTF-8 as such', () async {
      const mark = [0xef, 0xbb, 0xbf];
      const table = 'Café;12,5\r\nPiña;4\r\n';
      Future<ToolResult> replace(String name, List<int> old, String text) {
        fixture.file(name).writeAsBytesSync(old);
        return call('read_file', {
          'path': name,
        }).then((_) => call('write_file', {'path': name, 'content': text}));
      }

      final result = await replace(
        'ventas.csv',
        latin1.encode('Café;12,5\r\nPiña;3\r\n'),
        table,
      );
      expect(result.text, contains('UTF-8 with a byte order mark now'));
      final file = fixture.file('ventas.csv');
      expect(file.readAsBytesSync(), [...mark, ...utf8.encode(table)]);

      // It keeps the mark, and nobody has to hear of it again.
      final again = await call('write_file', {
        'path': 'ventas.csv',
        'content': 'Té;1',
      });
      expect(again.text, isNot(contains('mark')));
      expect(file.readAsBytesSync(), [...mark, ...utf8.encode('Té;1')]);

      await replace('wide.CSV', [0xff, 0xfe, 0xe9, 0], '\ufeffé');
      expect(fixture.file('wide.CSV').readAsBytesSync(), [
        ...mark,
        ...utf8.encode('é'),
      ]);

      for (final (name, old) in [
        ('plain.csv', utf8.encode('é')),
        ('notes.txt', latin1.encode('é')),
      ]) {
        await replace(name, old, 'è');
        expect(fixture.file(name).readAsStringSync(), 'è', reason: name);
        expect(fixture.file(name).readAsBytesSync(), hasLength(2));
      }
    });

    test('refuses content with the line numbers of read_file', () async {
      await fails('write_file', {
        'path': 'a.txt',
        'content': '1|a\n2|b\n3|c',
      }, 'line numbers');
    });

    test('refuses paths outside, directories and saved results', () async {
      Directory('${fixture.workspace}/d').createSync();
      Link('${fixture.workspace}/l').createSync(fixture.kernel.home);
      for (final (path, reason) in [
        ('../a', 'outside'),
        ('l/config.yaml', 'outside'),
        ('d', 'directory'),
        ('.', 'workspace itself'),
        ('.spill/x', 'only be read'),
      ]) {
        await fails('write_file', {'path': path, 'content': 'x'}, reason);
      }
    });

    test('warns about a syntax error it caused', () async {
      final result = await call('write_file', {
        'path': 'a.json',
        'content': '{"a": 1,}',
      });
      expect(result.isError, isFalse);
      expect(result.text, contains('syntax error'));
    });
  });

  group('patch', () {
    test('replaces text and shows the diff', () async {
      fixture.put('a.dart', 'final a = 1;\nfinal b = 2;\n');
      final result = await call('patch', {
        'path': 'a.dart',
        'old_string': 'final b = 2;',
        'new_string': 'final b = 3;',
      });
      expect(result.isError, isFalse, reason: result.text);
      expect(
        fixture.file('a.dart').readAsStringSync(),
        'final a = 1;\nfinal b = 3;\n',
      );
      expect('${result.data}', contains('+final b = 3;'));
    });

    test('changes nothing when the text is not there', () async {
      fixture.put('a.txt', 'one\n');
      await fails('patch', {
        'path': 'a.txt',
        'old_string': 'zebra crossing',
        'new_string': 'x',
      }, 'not');
      expect(fixture.file('a.txt').readAsStringSync(), 'one\n');
      await fails('patch', {
        'path': 'missing.txt',
        'old_string': 'a',
        'new_string': 'b',
      }, 'does not exist');
    });

    test('moves a whole directory, but not into itself', () async {
      fixture.put('old/a.txt', 'a');
      Future<ToolResult> move(String to) => fixture.call('patch', {
        'patch': '*** Begin Patch\n*** Move File: old -> $to\n*** End Patch',
      }, here);
      expect((await move('old/inside')).isError, isTrue);
      expect(fixture.file('old/a.txt').existsSync(), isTrue);
      final result = await move('new/place');
      expect(result.isError, isFalse, reason: result.text);
      expect(fixture.file('new/place/a.txt').readAsStringSync(), 'a');
    });

    test('applies a patch to several files at once', () async {
      fixture
        ..put('keep.txt', 'a\nb\nc\n')
        ..put('old.txt', 'bye\n')
        ..put('from.txt', 'move me\n');
      final result = await call('patch', {
        'mode': 'patch',
        'patch': '''
*** Begin Patch
*** Update File: keep.txt
@@
 a
-b
+B
 c
*** Add File: added.txt
+first
+second
*** Delete File: old.txt
*** Move File: from.txt -> sub/to.txt
*** End Patch''',
      });
      expect(result.isError, isFalse, reason: result.text);
      expect(fixture.file('keep.txt').readAsStringSync(), 'a\nB\nc\n');
      expect(fixture.file('added.txt').readAsStringSync(), 'first\nsecond\n');
      expect(fixture.file('old.txt').existsSync(), isFalse);
      expect(fixture.file('sub/to.txt').readAsStringSync(), 'move me\n');
    });

    for (final (kind, old, now) in [
      ('a picture', _png(1), _png(2)),
      ('a text', utf8.encode('old\n'), utf8.encode('new\n')),
    ]) {
      test('puts $kind in the place of one that it deletes', () async {
        fixture.file('a').writeAsBytesSync(now);
        fixture.file('b').writeAsBytesSync(old);
        final result = await fixture.call('patch', {
          'patch':
              '*** Begin Patch\n*** Delete File: b\n*** Move File: a -> b\n'
              '*** End Patch',
        }, here);
        expect(result.isError, isFalse, reason: result.text);
        expect(fixture.file('b').readAsBytesSync(), now);
        expect(fixture.file('a').existsSync(), isFalse);
        final thrownAway = [
          for (final entry in Directory(fixture.file('.trash').path).listSync())
            if (entry.path.endsWith('-b')) File(entry.path).readAsBytesSync(),
        ];
        expect(thrownAway, [old]);
      });
    }

    test('changes no file when one of them does not fit', () async {
      fixture
        ..put('one.txt', 'a\n')
        ..put('two.txt', 'b\n');
      await fails('patch', {
        'mode': 'patch',
        'patch': '''
*** Begin Patch
*** Update File: one.txt
-a
+A
*** Update File: two.txt
-something else entirely
+B
*** End Patch''',
      }, 'two.txt');
      expect(fixture.file('one.txt').readAsStringSync(), 'a\n');
    });

    test('refuses paths outside the workspace in a patch', () async {
      await fails('patch', {
        'mode': 'patch',
        'patch':
            '*** Begin Patch\n*** Add File: ../evil.txt\n+x\n*** End Patch',
      }, 'outside');
      expect(File('${fixture.directory.path}/evil.txt').existsSync(), isFalse);
    });
  });

  group('search_files', () {
    setUp(() {
      fixture
        ..put('src/a.dart', 'class Alpha {}\n// needle here\n')
        ..put('src/b.txt', 'needle\nNEEDLE\n')
        ..put('.gitignore', 'build/\n*.log\n')
        ..put('build/c.dart', 'needle\n')
        ..put('x.log', 'needle\n');
    });

    test('finds content and leaves ignored files out', () async {
      final result = await call('search_files', {'pattern': 'needle'});
      expect(result.text, mentions(['src/a.dart', 'src/b.txt']));
      expect(result.text, isNot(contains('build/')));
      expect(result.text, isNot(contains('x.log')));
    });

    test('finds files by name', () async {
      final result = await call('search_files', {
        'pattern': '*.dart',
        'target': 'files',
      });
      expect(result.text, contains('src/a.dart'));
      expect(result.text, isNot(contains('build/c.dart')));
    });

    test('explains a broken pattern, a missing directory and no '
        'matches', () async {
      await fails('search_files', {'pattern': '('}, 'pattern');
      await fails('search_files', {'pattern': 'a', 'path': 'no'}, 'not exist');
      await fails('search_files', {'pattern': 'a', 'path': '..'}, 'outside');
      final none = await call('search_files', {'pattern': 'zzzz'});
      expect(none.isError, isFalse);
      expect(none.text, contains('No '));
    });

    Future<String> found(String pattern, [JsonMap more = const {}]) async =>
        (await call('search_files', {'pattern': pattern, ...more})).text;

    test('looks into large files and other encodings', () async {
      fixture.put(
        'chat.txt',
        '${'some words of a chat\n' * 250000}the wifi password is tulip\n',
      );
      expect(
        await found('tulip', {'path': 'chat.txt', 'context': 1}),
        'chat.txt-250000-some words of a chat\n'
        'chat.txt:250001:the wifi password is tulip',
      );
      List<int> twoBytes(String text) => [
        for (final unit in text.codeUnits) ...[unit & 0xff, unit >> 8],
      ];
      fixture.file('old.txt').writeAsBytesSync([
        0xff,
        0xfe,
        ...twoBytes('a\r\ntulip fields'),
      ]);
      expect(await found('tulip', {'path': 'old.txt'}), contains(':2:tulip f'));
      fixture.file('big.txt').writeAsBytesSync([
        0xff,
        0xfe,
        ...twoBytes('${'niño y perro\n' * 60000}último tulipán'),
      ]);
      expect(
        await found('tulipán', {'path': 'big.txt'}),
        contains(':60001:último tulipán'),
      );
    });

    test('says which files it did not look into', () async {
      fixture.put('scan.pdf', '%PDF-1.7 tulip');
      fixture.file('a.png').writeAsBytesSync(png);
      await fails('search_files', {
        'pattern': 'tulip',
        'path': 'scan.pdf',
      }, 'the tool `pdf`');
      await fails('search_files', {
        'pattern': 'x',
        'path': 'a.png',
      }, 'not a text file');
      expect(await found('tulip'), contains('not plain text: scan.pdf, a.png'));
      // They are no news when there is something to show.
      expect(await found('needle'), isNot(contains('a.png')));
      fixture.put('huge.csv', 'text').openSync(mode: FileMode.append)
        ..truncateSync(60 * 1024 * 1024)
        ..closeSync();
      fixture.file('huge.csv').openSync(mode: FileMode.append)
        ..setPositionSync(0)
        ..writeStringSync('a' * 10000)
        ..closeSync();
      expect(await found('needle'), contains('too large: huge.csv (60.0 MB)'));
    });

    test('takes patterns as ripgrep does', () async {
      fixture.put('a.txt', 'Invoice 12\n');
      for (final pattern in [
        '(?i)invoice',
        '(?i)(?-m)invoice',
        '(?i)nothing|invoice',
        '(?i:invoice)',
        r'(?i)invoice[[:space:]]+\d+',
        r'^[[:upper:]][[:lower:]]+ [^[:alpha:]]+$',
        r'(?P<word>Inv\p{L}+)',
      ]) {
        expect(
          await found(pattern, {'path': 'a.txt'}),
          'a.txt:1:Invoice 12',
          reason: pattern,
        );
      }
      for (final (pattern, advice) in [
        ('a(?i)b', 'only work at the beginning'),
        ('a*+b', 'Possessive'),
        ('(?x)a', 'not known here'),
        ('[[:wrong:]]', 'not known here'),
        ('a(b', 'a backslash'),
      ]) {
        await fails('search_files', {'pattern': pattern}, advice);
      }
    });

    test('says what would be found if it were written otherwise', () async {
      fixture.put('a.txt', 'Invoice 12\nf(x) = 1\n');
      final none = await found('invoice');
      expect(none, mentions(['upper and lower case', ': 1,', 'a.txt', '(?i)']));
      expect(none, contains('in the workspace.'));
      expect(
        await found('f(x)'),
        contains('plain text: 1, the first in a.txt'),
      );
      expect(await found('zebra'), isNot(contains('(?i)')));
    });

    test('shows the lines around each match once', () async {
      fixture.put('n.txt', [for (var i = 1; i <= 20; i++) 'n$i'].join('\n'));
      const more = {'path': 'n.txt', 'context': 1};
      expect(
        await found(r'n(2|3|9)$', more),
        'n.txt-1-n1\nn.txt:2:n2\nn.txt:3:n3\nn.txt-4-n4\n--\n'
        'n.txt-8-n8\nn.txt:9:n9\nn.txt-10-n10',
      );
      expect(
        await found(r'n(2|3|9)$', {...more, 'offset': 1, 'limit': 1}),
        startsWith('n.txt:2:n2\nn.txt:3:n3\nn.txt-4-n4\n\nShowing 2 to 2 of 3'),
      );
    });

    test('does not follow links out of the workspace', () async {
      File('${fixture.directory.path}/s.txt').writeAsStringSync('needle');
      Link('${fixture.workspace}/out').createSync(fixture.directory.path);
      final result = await call('search_files', {'pattern': 'needle'});
      expect(result.text, isNot(contains('s.txt')));
    });

    test('a pattern that never ends is stopped with the turn', () async {
      fixture.put('evil.txt', '${'a' * 60}!');
      final cancel = CancelToken();
      final search = fixture.call(
        'search_files',
        {'pattern': r'^(a+)+$'},
        CallOptions(
          sessionId: here.sessionId,
          cancel: cancel,
          onStart: () => Future<void>.delayed(
            const Duration(milliseconds: 40),
            () => cancel.cancel('stop'),
          ),
        ),
      );
      await expectLater(search, throwsA(isA<CancelledException>()));
    });
  });
}

List<int> _png(int last) => [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, last, //
];
