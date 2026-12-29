import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show SocketRefused;
import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/connection/close_reason.dart';
import 'package:fc_whatsapp/src/connection/newest_revision.dart';
import 'package:fc_whatsapp/src/connection/stanzas.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';

void main() {
  test('understands every way to end a connection', () {
    WaNode error({String? code, String? conflict}) => WaNode(
      'stream:error',
      attributes: {'code': ?code},
      children: [
        if (conflict != null)
          WaNode('conflict', attributes: {'type': conflict}),
      ],
    );
    for (final (stanza, end, code) in [
      (error(code: '515'), WaEnd.restart, 515),
      (error(code: '516'), WaEnd.signedOut, 516),
      (error(code: '503'), WaEnd.lost, 503),
      (error(conflict: 'replaced'), WaEnd.replaced, 440),
      (error(code: '401', conflict: 'device_removed'), WaEnd.signedOut, 401),
      (error(), WaEnd.lost, null),
      (const WaNode('xmlstreamend'), WaEnd.lost, null),
      (const WaNode('failure'), WaEnd.lost, 500),
      (_failure(401), WaEnd.signedOut, 401),
      (_failure(402), WaEnd.blocked, 402),
      (_failure(403), WaEnd.blocked, 403),
      (_failure(405), WaEnd.outdated, 405),
      (_failure(409), WaEnd.outdated, 409),
      (_failure(411), WaEnd.signedOut, 411),
      (_failure(501), WaEnd.lost, 501),
    ]) {
      final closed = closedBy(stanza);
      expect((closed.end, closed.code), (end, code), reason: '$end $code');
    }
  });

  test('understands why there was no connection', () {
    expect(
      closedByError(const SocketException('no route')),
      closedAs(WaEnd.lost),
    );
    expect(
      closedByError(const SocketRefused(429, 'busy')),
      closedAs(WaEnd.slowDown, 429),
    );
    expect(
      closedByError(
        const HandshakeException(
          'Handshake error in client',
          OSError('CERTIFICATE_VERIFY_FAILED: self signed certificate'),
        ),
      ),
      closedAs(WaEnd.notWhatsApp),
    );
    expect(
      closedByError(const HandshakeException('Connection terminated')),
      closedAs(WaEnd.lost),
    );
  });

  test('acknowledges with what the server needs to find it', () {
    final message = acknowledgementOf(
      const WaNode(
        'message',
        attributes: {
          'id': 'M1',
          'from': '12036300000000001@g.us',
          'participant': '12025550102@s.whatsapp.net',
          'type': 'text',
          't': '1',
        },
      ),
      me: const WaAddress('12025550101', device: 3),
      error: 487,
    );
    expect(message.attributes, {
      'id': 'M1',
      'to': '12036300000000001@g.us',
      'class': 'message',
      'error': '487',
      'participant': '12025550102@s.whatsapp.net',
      'type': 'text',
      'from': '12025550101:3@s.whatsapp.net',
    });
    final receipt = acknowledgementOf(
      const WaNode('receipt', attributes: {'id': 'R1', 'from': 'x@lid'}),
      me: const WaAddress('12025550101', device: 3),
    );
    expect(receipt.attributes, {'id': 'R1', 'to': 'x@lid', 'class': 'receipt'});
  });

  test('writes numbers as the server wants them', () {
    expect(bigEndian(0x010203, 3), [1, 2, 3]);
    expect(bigEndian(5, 4), [0, 0, 0, 5]);
    expect(readBigEndian(Uint8List.fromList([1, 2, 3])), 0x010203);
    expect(readBigEndian(null), isNull);
    expect(readBigEndian(Uint8List(0)), isNull);
    expect(readBigEndian(Uint8List(7)), isNull);
  });

  test('finds the version in the page of WhatsApp Web', () {
    expect(
      revisionIn(r'x("{\"client_revision\":1060042999,\"a\":1}")'),
      1060042999,
    );
    expect(revisionIn('{"client_revision": 1060042999}'), 1060042999);
    expect(revisionIn('client_revision'), isNull);
    expect(revisionIn('{"client_revision":12345678901234567890}'), isNull);
  });
}

WaNode _failure(int reason) =>
    WaNode('failure', attributes: {'reason': '$reason'});
