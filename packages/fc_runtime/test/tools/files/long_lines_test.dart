import 'dart:convert';

import 'package:fc_runtime/src/tools/text_window.dart';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

/// What services answer and programs save is often one line for everything.
void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  Future<ToolResult> call(String name, JsonMap arguments) =>
      fixture.call(name, arguments, here);

  test('a line of many megabytes is folded at once', () {
    final line = '{"name":"Zoë 🙂","at":12},' * 400000;
    final watch = Stopwatch()..start();
    final folded = foldLongLines('first\n$line\n');
    // It took most of a minute when each piece copied the rest.
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(folded.replaceAll('\n', ''), 'first$line');
    expect(hasLongLines(folded), isFalse);
    expect(folded, startsWith('first\n{'));
    expect(folded, endsWith(',\n'));
  });

  /// Follows what each page says about the next one, and returns all of them.
  Future<String> readAll(String path) async {
    final seen = StringBuffer();
    JsonMap? next = const {};
    for (var i = 0; next != null; i++) {
      expect(i, lessThan(40), reason: 'This never ends.');
      final page = await call('read_file', {'path': path, ...next});
      expect(page.isError, isFalse, reason: page.text);
      seen.write(page.text);
      final on = RegExp(r'Read on with offset=(\d+)(?:, column=(\d+))?')
          .allMatches(page.text)
          .lastOrNull;
      next = on == null
          ? null
          : withoutNulls({
              'offset': int.parse(on[1]!),
              'column': on[2] == null ? null : int.parse(on[2]!),
            });
    }
    return '$seen';
  }

  test('a long answer on one line can be read and searched', () async {
    final server = await TestServer.start();
    server.text(
      '/api',
      jsonEncode({
        'items': [
          for (var i = 0; i < 6000; i++) {'id': i, 'name': 'customer-$i'},
        ],
      }),
      type: 'application/json',
    );
    final result = await call('http_request', {'url': '${server.url('/api')}'});
    final path = RegExp(r'\.spill/\S+').firstMatch(result.text)![0]!;
    final all = await readAll(path);
    for (final id in [0, 64, 3000, 5999]) {
      expect(all, contains('"customer-$id"'), reason: '$id');
    }
    final hit = await call('search_files', {
      'path': path,
      'pattern': 'customer-3000"',
    });
    expect(hit.text, contains('"customer-3000"'));
    expect(hit.text.length, lessThan(1000));
  });

  test('folding a line loses nothing and halves no character', () {
    final text = 'short\n${'🦋 a, ' * 1500}\n${'🦋' * 1500}x\n';
    final folded = foldLongLines(text);
    expect(folded.replaceAll('\n', ''), text.replaceAll('\n', ''));
    final lines = folded.split('\n');
    expect(
      lines.map((line) => line.length),
      everyElement(lessThanOrEqualTo(maxLineLength)),
    );
    expect(utf8.decode(utf8.encode(folded)), folded);
    // Words stay whole where there is a place between them.
    expect(lines[1], endsWith(', '));
  });

  test('a file with one long line can be replaced after reading it', () async {
    final text = jsonEncode(List.generate(9000, (i) => 'v$i'));
    fixture.put('data.json', text);
    const write = {'path': 'data.json', 'content': '[]'};
    await call('read_file', {'path': 'data.json', 'limit': 5});
    final early = await call('write_file', write);
    expect(early.isError, isTrue);
    expect(early.text, contains('offset=1, column=2001'));
    expect(await readAll('data.json'), contains('"v8999"'));
    final result = await call('write_file', write);
    expect(result.isError, isFalse, reason: result.text);
  });

  test('a long line among others is known once its end was read', () async {
    fixture.put('a.md', 'one\n${'x' * 2500}\nthree\n');
    const write = {'path': 'a.md', 'content': 'new'};
    final page = await call('read_file', {'path': 'a.md'});
    expect(page.text, contains('3|three'));
    expect(page.text, contains('column=2001'));
    expect((await call('write_file', write)).text, contains('offset=2'));
    final rest = await call('read_file', {
      'path': 'a.md',
      'offset': 2,
      'column': 2001,
    });
    expect(rest.text, startsWith('2|…${'x' * 500}\n3|three'));
    expect((await call('write_file', write)).isError, isFalse);
  });

  test('a column behind the end of the line is explained', () async {
    fixture.put('a.txt', 'short\n');
    final result = await call('read_file', {'path': 'a.txt', 'column': 50});
    expect(result.isError, isTrue);
    expect(result.text, contains('only 5 characters'));
  });

  test('a hit in a long line shows the place and not the beginning', () async {
    fixture.put('data.json', '${'a' * 5000}needle${'b' * 5000}');
    final result = await call('search_files', {'pattern': 'needle'});
    expect(result.text, contains('aaneedlebb'));
    expect(result.text.length, lessThan(600));
    final column = RegExp(r'column (\d+)').firstMatch(result.text)![1];
    expect(column, '5001');
  });
}
