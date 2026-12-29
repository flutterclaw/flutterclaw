import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart';
import 'package:test/test.dart';

void main() {
  MailDraft draft({
    String from = 'Me <me@example.com>',
    List<String> to = const ['ana@example.com'],
    List<String> cc = const [],
    List<String> bcc = const [],
    String subject = 'Hello',
    String text = 'Hi',
    String? html,
    List<DraftFile> files = const [],
  }) => MailDraft(
    from: parseAddresses(from).single,
    to: [for (final one in to) ...parseAddresses(one)],
    cc: [for (final one in cc) ...parseAddresses(one)],
    bcc: [for (final one in bcc) ...parseAddresses(one)],
    subject: subject,
    text: text,
    html: html,
    files: files,
    date: DateTime.utc(2027, 1, 4, 8),
    messageId: '<abc@example.com>',
    inReplyTo: '<m1@example.com>',
    references: const ['<m0@example.com>', '<m1@example.com>'],
  );

  test('a plain message is what everybody expects', () {
    expect(utf8.decode(draft(text: 'Hi\nBye').build()).split('\r\n'), [
      'From: Me <me@example.com>',
      'To: ana@example.com',
      'Subject: Hello',
      'Date: Mon, 04 Jan 2027 08:00:00 +0000',
      'Message-ID: <abc@example.com>',
      'In-Reply-To: <m1@example.com>',
      'References: <m0@example.com> <m1@example.com>',
      'MIME-Version: 1.0',
      'Content-Type: text/plain; charset=utf-8',
      'Content-Transfer-Encoding: 7bit',
      '',
      'Hi',
      'Bye',
      '',
    ]);
  });

  test('HTML goes with the same as plain text, also beside files', () {
    for (final files in <List<DraftFile>>[
      const [],
      [(name: 'b.txt', mimeType: 'text/csv', bytes: Uint8List(3))],
    ]) {
      final source = draft(
        text: 'As text',
        html: '<p>As <b>HTML</b></p>',
        files: files,
      ).build();
      final mail = MailMessage.parse(source);
      // Whoever reads text gets that one alone.
      expect(mail.texts.single.text.trimRight(), 'As text');
      expect(mail.attachments, hasLength(files.length));
      expect(
        utf8.decode(source).split('\r\n'),
        containsAllInOrder([
          startsWith('Content-Type: multipart/alternative;'),
          'Content-Type: text/plain; charset=utf-8',
          'As text',
          'Content-Type: text/html; charset=utf-8',
          '<p>As <b>HTML</b></p>',
        ]),
      );
    }
  });

  test('every language and every file arrives as it was sent', () {
    final long = 'Größe 你好 ' * 40;
    final file = Uint8List.fromList(List.generate(1000, (i) => i % 256));
    final source = draft(
      from: '"Jörg, der Größte" <me@example.com>',
      to: [for (var i = 0; i < 30; i++) '"Ana, $i" <ana$i@example.com>'],
      subject: long.trim(),
      text: 'Zeile\n.\n$long\nEnde ',
      files: [
        (name: 'Übung "1".pdf', mimeType: 'application/pdf', bytes: file),
        (name: 'b.txt', mimeType: 'no type', bytes: Uint8List(0)),
      ],
    ).build();
    expect(source.every((byte) => byte < 128), isTrue);
    for (final line in utf8.decode(source).split('\r\n')) {
      expect(line.length, lessThan(100));
      expect(line, isNot(contains('\n')));
    }
    final mail = MailMessage.parse(source);
    expect(mail.headers.subject, long.trim());
    expect(mail.headers.addresses('from').single.name, 'Jörg, der Größte');
    expect(mail.headers.addresses('to'), hasLength(30));
    expect(mail.headers.addresses('to').last.name, 'Ana, 29');
    expect(mail.texts.single.text.trimRight(), 'Zeile\n.\n$long\nEnde');
    expect(mail.attachments.first.name, 'Übung "1".pdf');
    expect(mail.attachments.first.bytes, file);
    expect(mail.attachments.last.mimeType, 'application/octet-stream');
  });

  test('nobody can add a header, and nobody hears of a blind copy', () {
    final mail = draft(
      subject: 'Hi\r\nBcc: spy@example.com',
      bcc: ['secret@example.com', 'ANA@example.com'],
    );
    final source = utf8.decode(mail.build());
    expect(source, isNot(contains('\r\nBcc')));
    expect(source, isNot(contains('secret@')));
    expect(mail.recipients, hasLength(2), reason: 'each once');
  });

  test('only blind copies still name somebody', () {
    final source = utf8.decode(draft(to: [], bcc: ['a@example.com']).build());
    expect(source, contains('To: undisclosed-recipients:;'));
  });
}
