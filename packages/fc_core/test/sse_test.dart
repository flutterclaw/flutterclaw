import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('decodes the same events whatever the chunking', () async {
    final body = utf8.encode(
      ': keepalive\r\n\r\nid: 7\r\nevent: delta\r\ndata: {"t":"ñandú 🐾"}\r\n\r\n'
      'data: one\ndata: two\n\n:ping\n\ndata: last',
    );
    final expected = [
      (id: '7', event: 'delta', data: '{"t":"ñandú 🐾"}'),
      (id: '7', event: null, data: 'one\ntwo'),
      (id: '7', event: null, data: 'last'),
    ];
    for (var size = 1; size <= 16; size++) {
      final chunks = [
        for (var i = 0; i < body.length; i += size)
          body.sublist(i, min(i + size, body.length)),
      ];
      expect(
        await decodeSse(Stream.fromIterable(chunks)).toList(),
        expected,
        reason: 'chunk size $size',
      );
    }
  });

  test('tells how long to wait, which is no event', () async {
    final waits = <Duration>[];
    final events = decodeSse(
      Stream.value(
        utf8.encode(
          'retry: 10000\n\nid: 1\nretry: 250\ndata: one\n\n'
          'retry: soon\n\nretry: -5\n\nretry\n\n',
        ),
      ),
      onRetry: waits.add,
    );
    expect(await events.toList(), [(id: '1', event: null, data: 'one')]);
    expect(waits, const [Duration(seconds: 10), Duration(milliseconds: 250)]);
  });

  test('encodes what it decodes', () async {
    final text =
        encodeSse('{"a":1}', event: 'x', id: '3') + encodeSse('[DONE]');
    expect(await decodeSse(Stream.value(utf8.encode(text))).toList(), [
      (id: '3', event: 'x', data: '{"a":1}'),
      (id: '3', event: null, data: '[DONE]'),
    ]);
  });
}
