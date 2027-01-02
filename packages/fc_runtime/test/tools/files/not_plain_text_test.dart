import 'dart:convert';

import '../../services/support/zip.dart';
import '../support/tool_fixture.dart';

final List<int> _letter = zipOf({
  '[Content_Types].xml': '',
  'word/document.xml':
      '<w:document xmlns:w="w"><w:body><w:p><w:r>'
      '<w:t>We meet on 3 March.</w:t></w:r></w:p></w:body></w:document>',
});

void main() {
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    fixture = ToolFixture.create();
    here = CallOptions(sessionId: fixture.session());
  });

  Future<ToolResult> call(String name, JsonMap arguments) =>
      fixture.call(name, arguments, here);

  Future<String> refusal(String name, JsonMap arguments) async {
    final result = await call(name, arguments);
    expect(result.isError, isTrue, reason: result.text);
    expect(result.wasExecuted, isFalse);
    return result.text;
  }

  test('plain text gets no name of an office file or a PDF', () async {
    for (final (path, way) in [
      ('letter.docx', 'make_document'),
      ('old/Letter.DOC', 'make_document'),
      ('costs.xlsx', '.csv'),
      ('talk.pptx', '.md'),
      ('report.pdf', 'make_document'),
      ('letter.rtf', r'{\rtf1'),
    ]) {
      for (final append in [false, true]) {
        final text = await refusal('write_file', {
          'path': path,
          'content': 'Dear Ana,\n\nthank you.\n',
          'append': append,
        });
        expect(text, contains(way));
      }
      expect(fixture.file(path).existsSync(), isFalse);
    }
  });

  test('a patch does not make such a file either', () async {
    fixture.put('notes.md', 'Dear Ana,\n');
    await refusal('patch', {
      'patch':
          '*** Begin Patch\n*** Add File: letter.docx\n+Dear Ana,\n'
          '*** End Patch',
    });
    await refusal('patch', {
      'patch':
          '*** Begin Patch\n*** Move File: notes.md -> letter.docx\n'
          '*** End Patch',
    });
    expect(fixture.file('letter.docx').existsSync(), isFalse);
    expect(fixture.file('notes.md').existsSync(), isTrue);
  });

  test('files that are what their name says can be written', () async {
    for (final (path, content) in [
      ('letter.rtf', r'{\rtf1\ansi Dear Ana}'),
      ('small.pdf', '%PDF-1.4\n%%EOF\n'),
      ('costs.csv', 'a,b\n1,2\n'),
    ]) {
      final made = await call('write_file', {'path': path, 'content': content});
      expect(made.isError, isFalse, reason: made.text);
    }
  });

  test('nobody is asked about a file that cannot be made', () async {
    await fixture.configure({
      'approvals': {
        'tools': {'write_file': 'ask'},
      },
    });
    await refusal('write_file', {'path': 'letter.docx', 'content': 'Hi'});
    expect(fixture.gate.requests, isEmpty);
    await call('write_file', {'path': 'letter.md', 'content': 'Hi'});
    expect(fixture.gate.requests, hasLength(1));
  });

  test('a document that was read is not said to be unread', () async {
    fixture.file('letter.docx').writeAsBytesSync(_letter);
    // The content counts, whatever the name says.
    fixture.file('letter').writeAsBytesSync(_letter);
    for (final path in ['letter.docx', 'letter']) {
      final read = await call('read_file', {'path': path});
      expect(read.text, contains('3 March'));
      for (final append in [false, true]) {
        expect(
          await refusal('write_file', {
            'path': path,
            'content': 'We meet on 4 March.',
            'append': append,
          }),
          allOf(contains('othing was written'), isNot(contains('Read it'))),
        );
      }
      expect(
        await refusal('patch', {
          'path': path,
          'old_string': '3 March',
          'new_string': '4 March',
        }),
        contains('under another name'),
      );
      expect(fixture.file(path).readAsBytesSync(), _letter);
    }
  });

  test('a document can be moved and deleted', () async {
    fixture.file('letter.docx').writeAsBytesSync(_letter);
    final moved = await call('patch', {
      'patch':
          '*** Begin Patch\n*** Move File: letter.docx -> old/letter.docx\n'
          '*** End Patch',
    });
    expect(moved.isError, isFalse, reason: moved.text);
    expect(fixture.file('old/letter.docx').readAsBytesSync(), _letter);
  });

  test('a table of text with the name of a workbook can be moved', () async {
    // So some banks hand out their statements.
    fixture.put('statement.xls', 'Date\tAmount\n2026-03-09\t12.50\n');
    final result = await call('patch', {
      'patch':
          '*** Begin Patch\n*** Move File: statement.xls -> bank/march.xls\n'
          '*** End Patch',
    });
    expect(result.isError, isFalse, reason: result.text);
    expect(fixture.file('bank/march.xls').existsSync(), isTrue);
  });

  test('a picture is not said to be unread', () async {
    fixture.file('photo').writeAsBytesSync([
      ...base64.decode('iVBORw0KGgo='),
      0,
      0,
      0,
    ]);
    expect(
      await refusal('write_file', {'path': 'photo', 'content': 'A cat'}),
      allOf(contains('a picture'), isNot(contains('Read it'))),
    );
  });

  test('RTF that was read can be written anew', () async {
    fixture.put('letter.rtf', r'{\rtf1\ansi We meet on 3 March.}');
    const arguments = {
      'path': 'letter.rtf',
      'content': r'{\rtf1\ansi We meet on 4 March.}',
    };
    expect(
      await refusal('write_file', arguments),
      contains('you have not read all of it'),
    );
    await call('read_file', {'path': 'letter.rtf'});
    final written = await call('write_file', arguments);
    expect(written.isError, isFalse, reason: written.text);
  });
}
