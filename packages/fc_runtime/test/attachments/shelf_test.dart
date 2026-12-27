import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/attachments/attachment_place.dart';
import 'package:fc_runtime/src/attachments/attachment_shelf.dart';
import 'package:fc_runtime/src/store/message_store.dart';

import '../tools/support/tool_fixture.dart';

MediaPart named(String? name, {String type = 'text/plain', String? hash}) =>
    MediaPart(
      mimeType: type,
      name: name,
      blob: BlobRef(path: '/x', sha256: hash ?? 'a' * 64, bytes: 1),
    );

void main() {
  test('names become safe ones that keep their ending', () {
    const h = 'aaaaaaaa';
    for (final (name, place) in [
      ('report.txt', 'report-$h.txt'),
      ('../../etc/passwd', 'passwd-$h.txt'),
      (r'C:\x\my file (1).PDF', 'my-file-1-$h.PDF'),
      (r'a; rm -rf $HOME `x`.sh', 'a-rm-rf-HOME-x-$h.sh'),
      ('-rf', 'rf-$h.txt'),
      ('.bashrc', 'file-$h.bashrc'),
      ('Grüße 你好.md', 'Grüße-你好-$h.md'),
      (null, 'file-$h.txt'),
      ('🎉🎉', 'file-$h.txt'),
    ]) {
      expect(attachmentPlace(named(name)), '$attachmentsFolder/$place');
    }
    final long = attachmentPlace(named('${'你' * 500}.txt'));
    expect(utf8.encode(long.split('/').last).length, lessThan(255));
    expect(
      attachmentPlace(named('a.txt', hash: 'b' * 64)),
      isNot(attachmentPlace(named('a.txt'))),
    );
  });

  group('In the workspace', () {
    late ToolFixture fixture;
    late AttachmentShelf shelf;
    late CallOptions here;
    late String sessionId;

    setUp(() {
      fixture = ToolFixture.create();
      shelf = AttachmentShelf(fixture.kernel);
      sessionId = fixture.session();
      here = CallOptions(sessionId: sessionId);
    });

    /// A file that came with a message of the session.
    Future<MediaPart> sent(String text, {String name = 'a.txt'}) async {
      final file = await fixture.kernel.media.import(
        Stream.value(utf8.encode(text)),
        name: name,
        mimeType: 'text/plain',
      );
      final part = MediaPart(
        mimeType: file.mimeType,
        name: file.name,
        blob: file.blob,
      );
      fixture.kernel.store.messages.append(
        sessionId,
        MessageDraft(
          role: 'user',
          at: fixture.clock.now(),
          text: 'Here',
          media: [part],
        ),
      );
      return part;
    }

    Future<void> place(MediaPart file) => shelf.place(
      file,
      workspace: fixture.workspace,
      cancel: CancelToken.never,
    );

    test('read_file opens a copy, as text of somebody else', () async {
      final file = await sent('One\nTwo');
      await place(file);
      final result = await fixture.call('read_file', {
        'path': attachmentPlace(file),
      }, here);
      expect(result.text, contains('2|Two'));
      expect(result.text, contains(untrusted));
    });

    test('a copy that is missing comes back when a tool names it', () async {
      final file = await sent('One\nTwo');
      expect(fixture.file(attachmentPlace(file)).existsSync(), isFalse);
      final result = await fixture.call('read_file', {
        'path': attachmentPlace(file),
      }, here);
      expect(result.text, contains('2|Two'));
      final other = await fixture.call('read_file', {
        'path': 'attachments/a-00000000.txt',
      }, here);
      expect(other.isError, isTrue);
    });

    test('a file of another agent does not', () async {
      final file = await sent('Private');
      await shelf.restoreNamed(
        {'path': attachmentPlace(file)},
        agentId: 'somebody',
        workspace: fixture.workspace,
        cancel: CancelToken.never,
      );
      expect(fixture.file(attachmentPlace(file)).existsSync(), isFalse);
    });

    test('a changed copy is kept when the file is sent again', () async {
      final file = await sent('One');
      await place(file);
      final copy = fixture.file(attachmentPlace(file))
        ..writeAsStringSync('Edited');
      await shelf.restoreNamed(
        {'path': attachmentPlace(file)},
        agentId: 'default',
        workspace: fixture.workspace,
        cancel: CancelToken.never,
      );
      expect(copy.readAsStringSync(), 'Edited');
      await place(file);
      expect(copy.readAsStringSync(), 'One');
      final aside = copy.path.replaceFirst('.txt', '-changed.txt');
      expect(File(aside).readAsStringSync(), 'Edited');
    });

    test('a link in place of the folder is not followed', () async {
      final outside = Directory('${fixture.directory.path}/outside')
        ..createSync();
      Link('${fixture.workspace}/$attachmentsFolder').createSync(outside.path);
      await place(await sent('One'));
      expect(outside.listSync(), isEmpty);
    });

    test('only old copies nobody changed are deleted', () async {
      final old = await sent('Old');
      final changed = await sent('Changed', name: 'b.txt');
      await place(old);
      await place(changed);
      fixture.file(attachmentPlace(changed)).writeAsStringSync('Mine');
      fixture.put('$attachmentsFolder/own.txt', 'Own');
      final longAgo = fixture.clock.now().subtract(const Duration(days: 40));
      for (final entry
          in fixture
              .file(attachmentsFolder)
              .parent
              .listSync(recursive: true)
              .whereType<File>()) {
        entry.setLastModifiedSync(longAgo);
      }
      final fresh = await sent('Fresh', name: 'c.txt');
      await place(fresh);
      await shelf.cleanUp();
      bool exists(MediaPart file) =>
          fixture.file(attachmentPlace(file)).existsSync();
      expect(exists(old), isFalse);
      expect(exists(changed), isTrue);
      expect(exists(fresh), isTrue);
      expect(fixture.file('$attachmentsFolder/own.txt').existsSync(), isTrue);
    });

    test('read_file reads an Office file and names the tool for PDF', () async {
      File('${fixture.workspace}/a.rtf').writeAsStringSync(r'{\rtf1 Hello}');
      final text = await fixture.call('read_file', {'path': 'a.rtf'}, here);
      expect(text.text, contains('1|Hello'));
      File('${fixture.workspace}/a.pdf').writeAsStringSync('%PDF-1.4\n');
      final pdf = await fixture.call('read_file', {'path': 'a.pdf'}, here);
      expect(pdf.isError, isTrue);
      expect(pdf.text, contains('`pdf`'));
    });
  });
}

const String untrusted = '<untrusted_tool_result';
