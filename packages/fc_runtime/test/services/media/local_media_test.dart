import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/media/local_media.dart';
import 'package:fc_runtime/src/services/media/mime_sniffer.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture.dart';

final List<int> _png = [0x89, ...'PNG\r\n'.codeUnits, 0x1a, 0x0a, 0, 1, 2, 3];

void main() {
  late Fixture f;
  setUp(() => f = Fixture.create());

  Future<Attachment> import(
    List<int> bytes, {
    String name = 'a.bin',
    String type = 'application/octet-stream',
  }) => f.media.import(
    Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += 3)
        bytes.sublist(i, i + 3 > bytes.length ? bytes.length : i + 3),
    ]),
    name: name,
    mimeType: type,
  );

  List<File> files() => [
    for (final entry in Directory('${f.home}/media').listSync(recursive: true))
      if (entry is File) entry,
  ];

  test('stores content once under its hash', () async {
    final a = await import(_png, name: 'cat.png');
    final b = await import(_png, name: 'copy.png');
    final sha = sha256.convert(_png).toString();
    expect(a.blob.sha256, sha);
    expect(a.blob.path, '${f.home}/media/${sha.substring(0, 2)}/$sha');
    expect(a.blob.bytes, _png.length);
    expect(a.id, isNot(b.id));
    expect(files(), hasLength(1));
    expect(await f.media.open(a.blob).expand((e) => e).toList(), _png);
    expect(f.media.attachment(a.id)!.name, 'cat.png');
    expect(f.media.attachment('nope'), isNull);
  });

  test('stops at the limit while reading and leaves nothing behind', () async {
    var produced = 0;
    Stream<List<int>> endless() async* {
      final chunk = Uint8List(4 * 1024 * 1024);
      while (true) {
        produced += chunk.length;
        yield chunk;
      }
    }

    await expectLater(
      f.media.import(endless(), name: 'x', mimeType: 'video/mp4'),
      refusedWith(RefusalReason.invalidParams),
    );
    expect(produced, lessThanOrEqualTo(LocalMedia.maxBytes + 4 * 1024 * 1024));
    expect(files(), isEmpty);
  });

  test('a source that breaks leaves nothing behind', () async {
    Stream<List<int>> broken() async* {
      yield [1, 2, 3];
      throw const HttpException('cut off');
    }

    await expectLater(
      f.media.import(broken(), name: 'x', mimeType: ''),
      throwsA(isA<HttpException>()),
    );
    expect(files(), isEmpty);
    await expectLater(import([]), refusedWith(RefusalReason.invalidParams));
  });

  test('a reference cannot point outside the store', () {
    File('${f.home}/secret').writeAsStringSync('x');
    for (final hash in ['../../secret', '', 'A' * 64]) {
      expect(
        () => f.media.open(
          BlobRef(path: '${f.home}/secret', sha256: hash, bytes: 1),
        ),
        refusedWith(RefusalReason.invalidParams),
      );
    }
    expect(
      () => f.media.open(
        BlobRef(path: '${f.home}/secret', sha256: 'a' * 64, bytes: 1),
      ),
      refusedWith(RefusalReason.notFound),
    );
  });

  test('the content decides about the type', () async {
    final fake = await import(
      utf8.encode('<html><script>'),
      name: 'photo.jpg',
      type: 'image/jpeg',
    );
    expect(fake.mimeType, 'text/plain');
    final real = await import(_png, name: 'x.txt', type: 'text/plain');
    expect(real.mimeType, 'image/png');
  });

  group('sniffing', () {
    String sniff(List<int> head, {String declared = '', String name = ''}) =>
        sniffMimeType(Uint8List.fromList(head), declared: declared, name: name);
    final mp4 = [0, 0, 0, 24, ...'ftypisom'.codeUnits, 0, 0];

    test('formats', () {
      expect(sniff([0xFF, 0xD8, 0xFF, 0xE0]), 'image/jpeg');
      expect(sniff('GIF89a..'.codeUnits), 'image/gif');
      expect(sniff('RIFF1234WEBPVP8 '.codeUnits), 'image/webp');
      expect(sniff('RIFF1234WAVEfmt '.codeUnits), 'audio/wav');
      expect(sniff('%PDF-1.7'.codeUnits), 'application/pdf');
      expect(sniff('OggS....'.codeUnits), 'audio/ogg');
      expect(sniff([0, 0, 0, 24, ...'ftypheic'.codeUnits, 0]), 'image/heic');
      expect(sniff(mp4), 'video/mp4');
      expect(sniff(mp4, declared: 'audio/mp4'), 'audio/mp4');
      expect(sniff([0xFF, 0xF1, 0x50, 0x80]), 'audio/aac');
      expect(sniff([0xFF, 0xFB, 0x90, 0x00]), 'audio/mpeg');
      expect(sniff([1, 2, 3, 0]), 'application/octet-stream');
    });

    test('office documents by their name', () {
      final zip = [...'PK'.codeUnits, 3, 4, 20, 0];
      expect(sniff(zip, name: 'a.zip'), 'application/zip');
      expect(sniff(zip, name: 'Plan.DOCX'), contains('wordprocessingml'));
      expect(sniff('hello'.codeUnits, name: 'a.docx'), 'text/plain');
    });

    test('text by claim or name', () {
      final text = 'a,b\n1,2'.codeUnits;
      expect(sniff(text, declared: 'text/csv; charset=utf-8'), 'text/csv');
      expect(sniff(text, name: 'a.csv'), 'text/csv');
      expect(sniff(text), 'text/plain');
      expect(
        sniff([0, 1, 2], declared: 'text/plain'),
        'application/octet-stream',
      );
      expect(sniff(text, declared: 'nonsense'), 'text/plain');
    });
  });

  test('names lose directories and invisible characters', () {
    expect(safeFileName('../../etc/passwd'), 'passwd');
    expect(safeFileName(r'C:\x\y.txt'), 'y.txt');
    expect(safeFileName('.bashrc'), 'bashrc');
    expect(safeFileName('invoice\u202efdp.exe'), 'invoicefdp.exe');
    expect(safeFileName(' \n'), 'file');
    final long = safeFileName('${'😀' * 200}.pdf');
    expect(long, endsWith('.pdf'));
    expect(long.runes.length, lessThanOrEqualTo(110));
  });

  group('unused files', () {
    test('go after 30 days, unless something needs them', () async {
      final unused = await import([1, 2, 3, 4]);
      final inMessage = await import([2, 2]);
      final inPrompt = await import([3, 3]);
      final inDelivery = await import([4, 4]);
      final session = await f.sessions.create(
        const NewSession(requestId: 's'),
        by: Principal.owner,
      );
      f.kernel.store.messages.append(
        session.id,
        MessageDraft(
          role: 'user',
          at: f.clock.now(),
          media: [MediaPart(mimeType: 'text/plain', blob: inMessage.blob)],
        ),
      );
      await f.prompts.submit(
        PromptSubmission(
          sessionId: session.id,
          submissionId: 'p',
          text: 'x',
          attachments: [inPrompt],
        ),
        by: Principal.owner,
      );
      f.deliveries.enqueueNow(
        OutgoingMessage(
          target: const DeliveryTarget(channel: 't', chatId: '1'),
          text: 'x',
          media: [MediaPart(mimeType: 'text/plain', blob: inDelivery.blob)],
        ),
      );

      f.clock.advance(const Duration(days: 29));
      expect(f.media.removeUnused(), 0);
      f.clock.advance(const Duration(days: 2));
      expect(f.media.removeUnused(), 4);
      expect(File(unused.blob.path).existsSync(), isFalse);
      expect(f.media.attachment(unused.id), isNull);
      for (final kept in [inMessage, inPrompt, inDelivery]) {
        expect(File(kept.blob.path).existsSync(), isTrue);
      }
    });

    test('stay while chats that may need them lie aside', () async {
      File old(Attachment file, int days) =>
          File(file.blob.path)
            ..setLastModifiedSync(f.clock.now().subtract(Duration(days: days)));
      final ofLostChat = old(await import([1, 2]), 60);
      final later = old(await import([3, 4]), 40);
      // A new database knows nothing of them.
      for (final file in [ofLostChat, later]) {
        f.kernel.store.attachments.forget(p.basename(file.path));
      }
      final at = f.clock.now().subtract(const Duration(days: 50));
      final name = '${f.home}/state.db.damaged-${at.millisecondsSinceEpoch}';
      final log = File('$name-wal')..writeAsStringSync('log');
      final damaged = File(name)
        ..writeAsStringSync('damaged')
        ..setLastModifiedSync(at.subtract(const Duration(days: 1)));

      expect(f.media.removeUnused(), 2);
      expect(ofLostChat.existsSync(), isTrue);
      expect(later.existsSync(), isFalse);

      // A backup writes the files anew, and the database last.
      ofLostChat.setLastModifiedSync(at.add(const Duration(days: 9)));
      damaged.setLastModifiedSync(at.add(const Duration(days: 9)));
      expect(f.media.removeUnused(), 0);

      damaged.deleteSync();
      expect(log.existsSync(), isTrue);
      expect(f.media.removeUnused(), 2);
    });

    test('a new import counts as a use', () async {
      final first = await import([1, 2, 3]);
      f.clock.advance(const Duration(days: 25));
      await import([1, 2, 3]);
      f.clock.advance(const Duration(days: 25));
      expect(f.media.removeUnused(), 0);
      expect(File(first.blob.path).existsSync(), isTrue);
    });
  });
}
