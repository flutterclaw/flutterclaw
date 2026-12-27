import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart' as fakes;
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/papers/phone_papers.dart';

final class _Reader implements PaperReader {
  NativeErrorCode? error;
  final List<String> calls = [];
  Completer<void>? busy;

  @override
  Future<({String id, int pages})> open(String path, {String? password}) async {
    if (error case final code?) throw NativeException(code, 'private');
    return (id: 'x', pages: 2);
  }

  @override
  Future<String> text(String id, int page) async {
    calls.add('text $page');
    await busy?.future;
    return 'Page $page';
  }

  @override
  Future<Uint8List> picture(String id, int page, {required int maxSize}) async {
    calls.add('picture $page $maxSize');
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<void> close(String id) async => calls.add('close');
}

Matcher _failed(String words) => throwsA(
  isA<PhoneFailed>().having((e) => e.message, 'message', contains(words)),
);

void main() {
  late Directory directory;
  late _Reader reader;
  late PhonePapers papers;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_papers_');
    addTearDown(() => directory.deleteSync(recursive: true));
    reader = _Reader();
    papers = PhonePapers(
      reader,
      files: TemporaryFiles(base: () async => directory),
    );
  });

  test('text and pictures of the pages there are', () async {
    final paper = await papers.open('/a.pdf');
    expect(await paper.text(2), 'Page 2');
    final picture = await paper.picture(1, maxSize: 100000);
    expect(File(picture.path).readAsBytesSync(), [1, 2, 3]);
    expect(reader.calls.last, 'picture 1 4096');
    await expectLater(paper.text(0), _failed('1 to 2'));
    await expectLater(paper.picture(3), _failed('1 to 2'));
  });

  test('says why it does not open', () async {
    for (final (code, password, words) in [
      (NativeErrorCode.protected, null, 'needs a password'),
      (NativeErrorCode.protected, 'x', 'different'),
      (NativeErrorCode.failed, null, 'not a PDF'),
      (NativeErrorCode.notFound, null, 'no such file'),
      (NativeErrorCode.unsupported, 'x', 'cannot open a PDF with a password'),
    ]) {
      reader.error = code;
      await expectLater(
        papers.open('/a.pdf', password: password),
        _failed(words),
      );
    }
  });

  test('reads with the phone', () async {
    final native = fakes.FakePapers()
      ..files['/a.pdf'] = (pages: ['One', ''], password: 'x');
    papers = PhonePapers(
      NativePaperReader(native),
      files: TemporaryFiles(base: () async => directory),
    );
    await expectLater(papers.open('/a.pdf'), _failed('needs a password'));
    final paper = await papers.open('/a.pdf', password: 'x');
    expect(paper.pages, 2);
    expect(await paper.text(1), 'One');
    expect(await paper.text(2), isEmpty);
    final picture = await paper.picture(1);
    expect((picture.width, picture.height), (1, 1));
    // An older Android draws the pages and does not read them.
    native.readsText = false;
    await expectLater(paper.text(1), _failed('as pictures'));
    await paper.close();
    expect(native.opened, isEmpty);
  });

  test('closes after the page that is being read, and only once', () async {
    final paper = await papers.open('/a.pdf');
    reader.busy = Completer();
    final text = paper.text(1);
    final closing = paper.close();
    final late = expectLater(paper.text(2), _failed('closed'));
    await pumpEventQueue();
    expect(reader.calls, ['text 1']);
    reader.busy!.complete();
    expect(await text, 'Page 1');
    await closing;
    await late;
    await paper.close();
    expect(reader.calls, ['text 1', 'close']);
  });
}
