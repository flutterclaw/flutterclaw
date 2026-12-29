import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart';
import 'package:fc_mail/src/message/charsets.dart';
import 'package:fc_mail/src/message/encoded_words.dart';
import 'package:fc_mail/src/message/mail_date.dart';
import 'package:fc_mail/src/message/mail_headers.dart';
import 'package:fc_mail/src/message/transfer_encoding.dart';
import 'package:test/test.dart';

void main() {
  MailMessage read(String source) =>
      MailMessage.parse(utf8.encode(source.replaceAll('\n', '\r\n')));

  group('headers', () {
    test('the examples of RFC 2047', () {
      for (final (written, meant) in const [
        ('=?ISO-8859-1?Q?a?=', 'a'),
        ('=?ISO-8859-1?Q?a?= b', 'a b'),
        ('=?ISO-8859-1?Q?a?= =?ISO-8859-1?Q?b?=', 'ab'),
        ('=?ISO-8859-1?Q?a?=  \r\n =?ISO-8859-1?Q?b?=', 'ab'),
        ('=?ISO-8859-1?Q?a_b?=', 'a b'),
        ('=?ISO-8859-1?Q?a?= =?ISO-8859-2?Q?_b?=', 'a b'),
        ('=?ISO-8859-1?Q?Patrik_F=E4ltstr=F6m?=', 'Patrik Fältström'),
        (
          '=?ISO-8859-1?B?SWYgeW91IGNhbiByZWFkIHRoaXMgeW8=?= '
              '=?ISO-8859-2?B?dSB1bmRlcnN0YW5kIHRoZSBleGFtcGxlLg==?=',
          'If you can read this you understand the example.',
        ),
      ]) {
        expect(decodeWords(written), meant);
      }
    });

    test('a character cut in two by a careless program is whole again', () {
      // "é" is C3 A9.
      expect(decodeWords('=?utf-8?Q?caf=C3?= =?utf-8?Q?=A9?='), 'café');
      expect(decodeWords('=?utf-8?B?w6k?='), 'é');
      expect(decodeWords('=?nonsense?Q?a=E9?='), 'aé');
      expect(decodeWords('=?utf-8?Q?broken'), '=?utf-8?Q?broken');
    });

    test('ids that cannot stand in an answer are left out', () {
      final headers = MailHeaders.parse(
        utf8.encode('References: <a@b> <ü@b> <c d@b> <e@b>\r\n\r\n'),
      );
      expect(headers.ids('references'), ['<a@b>', '<e@b>']);
    });

    test('the examples of RFC 2231', () {
      final long = HeaderValue.parse(
        'message/external-body; access-type=URL; URL*0="ftp://"; '
        'URL*1="cs.utk.edu/pub/moore/bulk-mailer/bulk-mailer.tar"',
      );
      expect(
        long.parameters['url'],
        'ftp://cs.utk.edu/pub/moore/bulk-mailer/bulk-mailer.tar',
      );
      final mixed = HeaderValue.parse(
        "application/x-stuff; title*0*=us-ascii'en'This%20is%20even%20more%20; "
        "title*1*=%2A%2A%2Afun%2A%2A%2A%20; title*2=\"isn't it!\"",
      );
      expect(
        mixed.parameters['title'],
        "This is even more ***fun*** isn't it!",
      );
      final name = HeaderValue.parse(
        "attachment; filename=\"_.pdf\"; filename*=UTF-8''%C3%9Cbung%201.pdf",
      );
      expect(name.parameters['filename'], 'Übung 1.pdf');
    });

    test('addresses in every form', () {
      final people = parseAddresses(
        '"Doe, Jane" <jane@example.com>, bob@example.com (Bob), '
        'Team: a@example.com, =?utf-8?Q?J=C3=B6rg?= <j@example.com>;, '
        r'"A \"B\" C" <c@example.com>',
      );
      expect(people.map((one) => '$one'), [
        'Doe, Jane <jane@example.com>',
        'Bob <bob@example.com>',
        'a@example.com',
        'Jörg <j@example.com>',
        'A "B" C <c@example.com>',
      ]);
      expect(MailAddress.tryParse('Ana <ana@example.com>')!.name, 'Ana');
      for (final wrong in [
        '', 'ana', 'ana@localhost', 'a@b.c, d@e.fg', 'a b@example', //
        'jörg@example.com',
        '..@example.com',
      ]) {
        expect(MailAddress.tryParse(wrong), isNull, reason: wrong);
      }
      expect(
        MailAddress.isUsable('a@example.com>\r\nRCPT TO:<x@b.com'),
        isFalse,
      );
    });

    test('dates', () {
      for (final (text, moment) in [
        (
          'Fri, 21 Nov 1997 09:55:06 -0600',
          DateTime.utc(1997, 11, 21, 15, 55, 6),
        ),
        ('4 Jan 2027 08:00 +0100 (CET)', DateTime.utc(2027, 1, 4, 7)),
        ('Mon, 4 Jan 27 08:00:00 PST', DateTime.utc(2027, 1, 4, 16)),
        ('Mon, 4 Jan 2027 08:00:00 GMT', DateTime.utc(2027, 1, 4, 8)),
      ]) {
        expect(parseMailDate(text), moment);
      }
      expect(parseMailDate('yesterday'), isNull);
      expect(
        formatMailDate(DateTime.utc(2027, 1, 4, 8)),
        'Mon, 04 Jan 2027 08:00:00 +0000',
      );
    });
  });

  group('bodies', () {
    test('text beside HTML, a picture inside and a file', () {
      final mail = read('''
Subject: Invoice
Content-Type: multipart/mixed; boundary="outer"

This is for old programs.
--outer
Content-Type: multipart/alternative; boundary=inner

--inner
Content-Type: text/plain; charset=iso-8859-1
Content-Transfer-Encoding: quoted-printable

Gr=FC=DFe =
und Dank
--inner
Content-Type: multipart/related; boundary=deep

--deep
Content-Type: text/html

<b>Grüße</b>
--deep
Content-Type: image/png; name=logo.png
Content-ID: <logo>
Content-Transfer-Encoding: base64

iVBO
Rw0K
--deep--
--inner--
--outer
Content-Type: application/pdf
Content-Disposition: attachment; filename="invoice 7.pdf"
Content-Transfer-Encoding: base64

JVBERg==
--outer--
Rest
''');
      expect(mail.texts.single.isHtml, isFalse);
      expect(mail.texts.single.text, 'Grüße und Dank');
      expect(mail.attachments.map((file) => file.name), [
        'logo.png', 'invoice 7.pdf', //
      ]);
      expect(mail.attachments.first.isInline, isTrue);
      expect(utf8.decode(mail.attachments.last.bytes), '%PDF');
    });

    test('HTML alone, or beside a plain text that says nothing', () {
      final mail = read('''
Content-Type: multipart/alternative; boundary=x

--x
Content-Type: text/plain


--x
Content-Type: text/html; charset=utf-8

<p>Hallo</p>
--x--''');
      expect(mail.texts.single, (text: '<p>Hallo</p>', isHtml: true));
      final page = MailMessage.parse(
        latin1.encode(
          'Content-Type: text/html\r\n\r\n'
          '<meta charset="windows-1251"><p>\xcf\xf0\xe8\xe2\xe5\xf2</p>',
        ),
      );
      expect(page.texts.single.text, contains('Привет'));
    });

    test('a message inside a message is a file', () {
      final mail = read('''
Content-Type: multipart/mixed; boundary=x

--x

See below.
--x
Content-Type: message/rfc822

Subject: Old one
From: ana@example.com

Hi
--x--''');
      expect(mail.texts.single.text, 'See below.');
      expect(mail.attachments.single.name, 'Old one.eml');
    });

    test('lines broken for old screens are whole again', () {
      final mail = read('''
Content-Type: text/plain; format=flowed

Some words that go \non in the next line.
> quoted \n> as well
-- \nAna''');
      expect(
        mail.texts.single.text,
        'Some words that go on in the next line.\n> quoted as well\n-- \nAna',
      );
    });

    test('a line of nothing but the space that joins it can be read', () {
      final mail = read(
        'Content-Type: text/plain; format=flowed; delsp=yes\n\n'
        'One \n \ntwo\n> three \n> \n> four',
      );
      expect(mail.texts.single.text, 'Onetwo\n> threefour');
    });

    test('an encrypted one says so', () {
      final mail = read('''
Content-Type: multipart/encrypted; boundary=x

--x
Content-Type: application/pgp-encrypted

Version: 1
--x--''');
      expect(mail.isEncrypted, isTrue);
      expect(mail.texts, isEmpty);
    });

    test('whatever is broken, what can be read is read', () {
      expect(read('').texts.single.text, isEmpty);
      expect(read('no headers at all').texts.single.text, isEmpty);
      final cut = read('''
Content-Type: multipart/mixed; boundary=x

--x
Content-Type: text/plain

Hello
--x
Content-Type: image/jpeg; name="a.jpg"
Content-Transfer-Encoding: base64

/9j/4AA''');
      expect(cut.texts.single.text, 'Hello');
      expect(cut.attachments.single.bytes, [0xff, 0xd8, 0xff, 0xe0, 0x00]);
    });

    test('thousands of parts, one inside the other, end somewhere', () {
      final deep = StringBuffer();
      for (var i = 0; i < 3000; i++) {
        deep.write('Content-Type: multipart/mixed; boundary=b$i\n\n--b$i\n');
      }
      expect(read('$deep').attachments, isEmpty);
      final wide =
          'Content-Type: multipart/mixed; boundary=x\n\n'
          '${'--x\nContent-Type: a/b\n\n.\n' * 5000}';
      expect(read(wide).attachments.length, lessThan(501));
    });

    test('any bytes at all are read without an error', () {
      final random = Random(7);
      const pieces = [
        'Content-Type: ', 'multipart/mixed', '; boundary=', 'x', '\r\n', //
        '--x', '\r\n\r\n', '=?utf-8?Q?', '?=', '"', '(', '<', '=C3', '*0*=',
        'text/plain', 'charset=gbk', 'base64', 'Content-Transfer-Encoding: ',
        'format=flowed', '> ', ' ', '; delsp=yes',
      ];
      for (var i = 0; i < 2000; i++) {
        final source = BytesBuilder();
        for (var j = random.nextInt(60); j > 0; j--) {
          source.add(
            random.nextInt(8) == 0
                ? [random.nextInt(256), random.nextInt(256)]
                : utf8.encode(pieces[random.nextInt(pieces.length)]),
          );
        }
        final mail = MailMessage.parse(source.takeBytes());
        mail.headers.addresses('from');
      }
    });
  });

  group('character sets', () {
    test('of the whole world', () {
      const texts = {
        'iso-8859-2': ('Zażółć gęślą jaźń', 'ISO-8859-2'),
        'windows-1251': ('Съешь же ещё', 'CP1251'),
        'koi8-r': ('Съешь же ещё', 'KOI8-R'),
        'iso-8859-7': ('Καλημέρα', 'ISO-8859-7'),
        'windows-1255': ('שלום', 'CP1255'),
        'windows-1256': ('مرحبا', 'CP1256'),
        'tis-620': ('สวัสดี', 'TIS-620'),
        'gb2312': ('你好，世界', 'GB2312'),
        'gbk': ('镕', 'GBK'),
        'gb18030': ('你好 €㐀𠀀😀ü꧁ﾊ', 'GB18030'),
        'big5': ('你好，世界', 'BIG5'),
        'euc-kr': ('안녕하세요', 'EUC-KR'),
        'ks_c_5601-1987': ('똠방각하', 'CP949'),
        'shift_jis': ('こんにちは ﾊﾛｰ 表', 'SHIFT_JIS'),
        'euc-jp': ('こんにちは ﾊﾛｰ 漢字', 'EUC-JP'),
        'iso-2022-jp': ('こんにちは abc 漢字', 'ISO-2022-JP'),
        'utf-16': ('Hallo 你好', 'UTF-16'),
      };
      for (final MapEntry(key: name, value: (text, set)) in texts.entries) {
        final result = Process.runSync('sh', [
          '-c',
          r'printf %s "$0" | iconv -f UTF-8 -t "$1"',
          text,
          set,
        ], stdoutEncoding: null);
        final bytes = result.stdout as List<int>;
        expect(bytes, isNotEmpty, reason: name);
        expect(decodeCharset(bytes, name), text, reason: name);
      }
    }, onPlatform: const {'windows': Skip('Needs iconv')});

    test('with a wrong name, or none', () {
      expect(decodeCharset(utf8.encode('Größe'), null), 'Größe');
      expect(decodeCharset([0x47, 0xf6], 'nonsense'), 'Gö');
      expect(decodeCharset([0x80], 'iso-8859-1'), '€');
      expect(decodeCharset([0x47, 0xc3], 'utf-8'), 'G\ufffd');
      expect(decodeCharset([0x81, 0x41, 0xff], 'gbk'), hasLength(2));
      expect(decodeCharset([0xc4], 'big5'), '\ufffd');
    });
  });

  test('base64 and quoted-printable, there and back', () {
    for (final text in ['', 'a', 'ab', 'abc', 'äöü=\t \r\n .\r\nx ' * 9]) {
      final bytes = utf8.encode(text);
      expect(decodeBase64(encodeBase64Lines(bytes)), bytes);
      final quoted = encodeQuotedPrintable(text);
      expect(decodeQuotedPrintable(utf8.encode(quoted)), bytes);
      expect(quoted.split('\r\n').every((line) => line.length <= 76), isTrue);
    }
    expect(utf8.decode(decodeBase64(utf8.encode('YQ==Yg=='))), 'ab');
  });
}
