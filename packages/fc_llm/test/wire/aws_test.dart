import 'dart:convert';

import 'package:fc_llm/src/wire/aws_event_stream.dart';
import 'package:fc_llm/src/wire/sigv4.dart';
import 'package:test/test.dart';

void main() {
  const keys = 'AKIDEXAMPLE:wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY';
  final now = DateTime.utc(2015, 8, 30, 12, 36);

  Map<String, String> sign(Uri uri, {String secret = keys}) => signAwsRequest(
    method: 'GET',
    uri: uri,
    body: const [],
    keys: AwsKeys.tryParse(secret)!,
    region: 'us-east-1',
    service: 'service',
    now: now,
    headers: const {},
  );

  test("AWS's own example signs to the published value", () {
    final headers = sign(Uri.parse('https://example.amazonaws.com/'));
    expect(
      headers['authorization'],
      contains(
        '5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31',
      ),
    );
  });

  test('a session token is signed too', () {
    final headers = sign(
      Uri.parse('https://example.amazonaws.com/'),
      secret: '$keys:token',
    );
    expect(headers['x-amz-security-token'], 'token');
    expect(headers['authorization'], contains('x-amz-security-token'));
  });

  test('what was sent in the path is encoded once more', () {
    // The colon travels as it is, and AWS escapes it before it verifies.
    final raw = Uri.parse('https://h/model/anthropic.claude-v2:1/converse');
    expect(raw.path, contains(':'));
    expect(canonicalAwsPath(raw), '/model/anthropic.claude-v2%3A1/converse');
    final escaped = Uri.parse('https://h/model/a%2Fb/converse');
    expect(canonicalAwsPath(escaped), '/model/a%252Fb/converse');
  });

  test('incomplete keys are refused', () {
    expect(AwsKeys.tryParse('only-one-part'), isNull);
    expect(AwsKeys.tryParse(''), isNull);
  });

  group('event stream', () {
    final frame = encodeAwsFrame({
      ':event-type': 'messageStart',
    }, utf8.encode('{"role":"assistant"}'));

    test('frames survive any split', () async {
      final bytes = [...frame, ...frame];
      for (var size = 1; size < bytes.length; size += 3) {
        final frames = await decodeAwsFrames(
          Stream.fromIterable([
            for (var i = 0; i < bytes.length; i += size)
              bytes.sublist(i, (i + size).clamp(0, bytes.length)),
          ]),
        ).toList();
        expect(frames.map((f) => f.type), ['messageStart', 'messageStart']);
        expect(frames.first.text, '{"role":"assistant"}');
      }
    });

    test('every damaged byte is noticed', () async {
      for (var i = 0; i < frame.length; i++) {
        final damaged = [...frame]..[i] ^= 1;
        await expectLater(
          decodeAwsFrames(Stream.value(damaged)).toList(),
          throwsFormatException,
          reason: 'byte $i',
        );
      }
    });

    test('CRC-32 matches the check value', () {
      expect(crc32(ascii.encode('123456789')), 0xcbf43926);
    });
  });
}
