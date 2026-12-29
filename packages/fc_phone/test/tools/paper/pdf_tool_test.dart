import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/paper/pdf_tool.dart';
import 'package:fc_phone/src/tools/support/tool_error.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import '../web/tool_kit.dart';

ToolKit _kit(List<String> pages, {String? password}) {
  final kit = ToolKit(const [PdfTool()]);
  File('${kit.workspace.path}/a.pdf').writeAsStringSync('%PDF');
  kit.phone.papers!.documents['a.pdf'] = FakeDocument(
    pages,
    password: password,
  );
  addTearDown(() => expect(kit.phone.papers!.openCount, 0));
  return kit;
}

void main() {
  test('reads the text of pages', () async {
    final kit = _kit(['One', 'Two', '']);
    expect(
      await kit.ok('pdf', {'path': 'a.pdf'}),
      'a.pdf, 3 pages.\n\n[Page 1]\nOne\n\n[Page 2]\nTwo\n\n'
      '[Page 3]\n(no text)\n\n'
      '1 of these pages have no text and may be scans: use as pictures.',
    );
    expect(
      await kit.ok('pdf', {'path': 'a.pdf', 'pages': '2'}),
      'a.pdf, 3 pages.\n\n[Page 2]\nTwo',
    );
  });

  test('never returns the whole of a big document', () async {
    final kit = _kit([for (var i = 1; i <= 300; i++) 'Page $i. ${'x' * 5000}']);
    final text = await kit.ok('pdf', {'path': 'a.pdf'});
    expect(text.length, lessThan(26000));
    expect(text, endsWith('call pdf again with pages 5-300.'));
    expect(
      kit.phone.called.where((name) => name == 'paper.text').length,
      lessThan(7),
    );
    final short = _kit([for (var i = 1; i <= 300; i++) '$i']);
    expect(
      await short.ok('pdf', {'path': 'a.pdf', 'pages': '10-'}),
      endsWith('call pdf again with pages 60-300.'),
    );
  });

  test('reads a page that is too long by itself in parts', () async {
    // Characters of two halves each, one of which would be cut.
    final long = 'x${'😀' * 15000}';
    final kit = _kit([long, 'z']);
    final first = await kit.ok('pdf', {'path': 'a.pdf'});
    expect(first.length, lessThan(25000));
    expect(first, endsWith('again with pages 1-2 and offset 23999.'));
    final second = await kit.ok('pdf', {
      'path': 'a.pdf',
      'pages': '1-2',
      'offset': 23999,
    });
    expect(second, contains('[Page 1 from character 23999]\n😀'));
    expect(second, endsWith('[Page 2]\nz'));
    expect(
      '😀'.allMatches(first).length + '😀'.allMatches(second).length,
      15000,
    );
    expect(
      await kit.refused('pdf', {'path': 'a.pdf', 'pages': '2', 'offset': 1}),
      'Page 2 has only 1 characters.',
    );
  });

  test('gives pictures of a few pages and leaves no files', () async {
    final kit = _kit(['', '', '', '', '', '']);
    final result = await kit.call('pdf', {'path': 'a.pdf', 'as': 'pictures'});
    expect(result.media, hasLength(4));
    expect(result.media.first.name, 'a-1.png');
    expect(result.text, contains('pages 1, 2, 3, 4.'));
    expect(result.text, endsWith('call pdf again with pages 5-6.'));
  });

  test('reads several files, each with its share', () async {
    final kit = _kit([for (var i = 1; i <= 90; i++) 'A$i ${'x' * 3000}']);
    for (final (name, pages) in [
      ('b.pdf', ['Bill']),
      ('c.pdf', [for (var i = 1; i <= 80; i++) 'C$i ${'x' * 3000}']),
      ('secret.pdf', ['Secret']),
    ]) {
      File('${kit.workspace.path}/$name').writeAsStringSync('%PDF');
      kit.phone.papers!.documents[name] = FakeDocument(
        pages,
        password: name == 'secret.pdf' ? 'pw' : null,
      );
    }
    final call = {
      'paths': ['a.pdf', 'b.pdf', 'c.pdf', 'secret.pdf', 'none.pdf'],
    };
    final text = await kit.ok('pdf', call);
    final parts = text.split('\n\n---\n\n');
    expect(parts, hasLength(5));
    expect(parts[0], startsWith('a.pdf, 90 pages.\n\n[Page 1]\nA1'));
    expect(parts[0], endsWith('call pdf again with pages 5-90.'));
    expect(parts[1], 'b.pdf, 1 page.\n\n[Page 1]\nBill');
    expect(parts[2], contains('[Page 3]\nC3'));
    expect(parts[3], contains('needs a password'));
    expect(parts[4], startsWith('none.pdf: '));
    expect(text.length, lessThan(25000));
    expect((await kit.card('pdf', call)).action, contains('c.pdf'));
    expect(
      await kit.refused('pdf', {
        'paths': [for (var i = 0; i < 11; i++) '$i.pdf'],
      }),
      contains('10'),
    );
    expect(
      await kit.refused('pdf', {...call, 'as': 'pictures'}),
      contains('one file at a time'),
    );
  });

  test('passes on that a password is missing', () async {
    final kit = _kit(['Secret'], password: 'pw');
    expect(
      await kit.refused('pdf', {'path': 'a.pdf'}),
      contains('needs a password'),
    );
    expect(
      await kit.ok('pdf', {'path': 'a.pdf', 'password': 'pw'}),
      contains('Secret'),
    );
  });

  test('reads only files of the workspace', () async {
    final kit = _kit(['One']);
    Link('${kit.workspace.path}/l.pdf').createSync('/etc/hosts');
    for (final path in ['/etc/hosts', '../x.pdf', 'l.pdf', 'none.pdf']) {
      await kit.refused('pdf', {'path': path});
    }
    expect(kit.phone.calls, isEmpty);
  });

  test('closes the file when the call is cancelled', () async {
    for (final step in ['papers.open', 'paper.text']) {
      final kit = _kit(['One']);
      final held = kit.phone.hold(step);
      final cancel = CancelToken();
      final call = kit.call('pdf', {'path': 'a.pdf'}, cancel: cancel);
      await pumpEventQueue();
      cancel.cancel();
      await expectLater(call, throwsA(isA<CancelledException>()));
      held.complete();
      await pumpEventQueue();
      expect(kit.phone.papers!.openCount, 0, reason: step);
    }
  });

  test('understands ranges and refuses nonsense', () {
    expect(readPages(null, 3), [1, 2, 3]);
    expect(readPages('2', 3), [2]);
    expect(readPages('2-', 4), [2, 3, 4]);
    expect(readPages(' 5 - 9 , 1,2', 7), [1, 2, 5, 6, 7]);
    expect(readPages('1–2', 7), [1, 2]);
    for (final text in ['0', '8', '3-2', 'a', '1-2-3', '-', ',', '99999999']) {
      expect(
        () => readPages(text, 7),
        throwsA(isA<PhoneToolError>()),
        reason: text,
      );
    }
  });

  test('writes ranges the way it reads them', () {
    for (final pages in [
      [1],
      [1, 2, 3, 7, 9, 10],
    ]) {
      expect(readPages(writePages(pages), 20), pages);
    }
  });

  test('takes an address, which the runtime turns into a file', () async {
    final kit = _kit(['One']);
    final tool = kit.tools.tools.single;
    expect(tool.download, (address: 'url', path: 'path'));
    final card = await kit.card('pdf', {'url': 'https://example.com/a.pdf'});
    expect(card.action, contains('https://example.com/a.pdf'));
  });

  test('there is no tool on a phone without a reader', () {
    expect(
      ToolKit(const [PdfTool()], phone: FakePhone()..papers = null).tools.tools,
      isEmpty,
    );
  });
}
