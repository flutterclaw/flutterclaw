import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/noise/frame_reader.dart';
import 'package:fc_whatsapp/src/noise/handshake.dart';
import 'package:fc_whatsapp/src/noise/noise_state.dart';
import 'package:fc_whatsapp/src/noise/server_certificate.dart';
import 'package:fc_whatsapp/src/noise/server_handshake.dart';
import 'package:fc_whatsapp/src/proto/handshake_messages.dart';
import 'package:fc_whatsapp/src/proto/proto_reader.dart';
import 'package:test/test.dart';

final _root = CurveKeyPair.generate();
final _noiseKey = CurveKeyPair.generate();
final _payload = utf8.encode('who I am');

final Matcher _throwsNotWhatsApp = throwsA(
  isA<WaClosed>().having((closed) => closed.end, 'end', WaEnd.notWhatsApp),
);

/// The only frame in [bytes].
Uint8List _frame(Uint8List bytes) => FrameReader().add(bytes).single;

Uint8List _hello(ClientHandshake client) =>
    _frame(Uint8List.sublistView(client.hello(), noisePrologue.length));

/// What the client says to a server that shows [certificates], after [change]
/// has had its way with the answer.
(Uint8List, NoiseTransport) _talk(
  Uint8List Function(Uint8List serverKey) certificates, {
  Uint8List Function(Uint8List answer)? change,
}) {
  final client = ClientHandshake(rootKey: _root.publicKey);
  final key = CurveKeyPair.generate();
  final server = ServerHandshake(
    serverKey: key,
    certificates: certificates(key.publicKey),
  );
  final answer = _frame(server.answer(_hello(client)));
  return client.finish(
    change == null ? answer : change(answer),
    noiseKey: _noiseKey,
    payload: _payload,
  );
}

Uint8List _good(Uint8List key) => certificatesFor(key, root: _root);

/// [serverHello] with another value.
Uint8List _changed(
  Uint8List answer, {
  Uint8List? ephemeral,
  Uint8List? encryptedStatic,
  Uint8List? payload,
}) {
  final hello = HandshakeMessage.read(ProtoReader(answer)).serverHello!;
  return HandshakeMessage(
    serverHello: ServerHello(
      ephemeral: ephemeral ?? hello.ephemeral,
      encryptedStatic: encryptedStatic ?? hello.encryptedStatic,
      payload: payload ?? hello.payload,
    ),
  ).toBytes();
}

void main() {
  test('says byte for byte what the specification of Noise says', () {
    final json = jsonDecode(
      File('test/vectors/noise_handshake.json').readAsStringSync(),
    ) as Map<String, Object?>;
    Uint8List value(String name) => base64Decode(json[name]! as String);
    List<Uint8List> values(String name) => [
      for (final text in json[name]! as List) base64Decode(text as String),
    ];
    final client = ClientHandshake(
      ephemeral: CurveKeyPair.fromPrivate(value('clientEphemeral')),
      rootKey: value('rootKey'),
    );
    expect(client.hello(), value('hello'));
    final (finish, transport) = client.finish(
      _frame(value('answer')),
      noiseKey: CurveKeyPair.fromPrivate(value('clientKey')),
      payload: value('payload'),
    );
    expect(finish, value('finish'));
    expect([
      for (final text in ['one', 'two', 'three'])
        transport.seal(utf8.encode(text)),
    ], values('sent'));
    expect(
      [
        for (final frame in values('received'))
          utf8.decode(transport.open(_frame(frame))),
      ],
      ['eins', 'zwei', 'drei'],
    );
  });

  test('leads both sides to the same keys', () {
    final client = ClientHandshake(rootKey: _root.publicKey);
    final key = CurveKeyPair.generate();
    final server = ServerHandshake(
      serverKey: key,
      certificates: _good(key.publicKey),
    );
    final (finish, ours) = client.finish(
      _frame(server.answer(_hello(client))),
      noiseKey: _noiseKey,
      payload: _payload,
    );
    final (clientKey, payload, theirs) = server.accept(_frame(finish));
    expect(clientKey, _noiseKey.publicKey);
    expect(payload, _payload);
    for (var i = 0; i < 300; i++) {
      final text = utf8.encode('$i');
      expect(theirs.open(_frame(ours.seal(text))), text);
      expect(ours.open(_frame(theirs.seal(text))), text);
    }
  });

  test('begins with the place where the last connection ended', () {
    final client = ClientHandshake();
    final routed = client.hello(routingInfo: Uint8List.fromList([8, 9, 7]));
    expect(routed.sublist(0, 10), [0x45, 0x44, 0, 1, 0, 0, 3, 8, 9, 7]);
    expect(routed.sublist(10), client.hello());
    expect(client.hello(routingInfo: Uint8List(0)), client.hello());
  });

  group('tells nothing to a server', () {
    test('whose certificates another root signed', () {
      expect(
        () => _talk((key) {
          return certificatesFor(key, root: CurveKeyPair.generate());
        }),
        _throwsNotWhatsApp,
      );
    });

    test('that shows the certificates of another one', () {
      expect(
        () => _talk((_) => _good(CurveKeyPair.generate().publicKey)),
        _throwsNotWhatsApp,
      );
    });

    test('whose certificates name other issuers', () {
      expect(
        () => _talk(
          (key) => certificatesFor(key, root: _root, intermediateIssuer: 1),
        ),
        _throwsNotWhatsApp,
      );
      expect(
        () => _talk((key) => certificatesFor(key, root: _root, leafIssuer: 4)),
        _throwsNotWhatsApp,
      );
    });

    test('without certificates, or with half of them', () {
      expect(() => _talk((_) => Uint8List(0)), _throwsNotWhatsApp);
      expect(() => _talk((_) => Uint8List(40)), _throwsNotWhatsApp);
      expect(
        () => _talk(
          (key) => CertificateChain(
            leaf: CertificateChain.read(ProtoReader(_good(key))).leaf,
          ).toBytes(),
        ),
        _throwsNotWhatsApp,
      );
    });

    test('whose answer was changed on the way', () {
      for (final change in <Uint8List Function(Uint8List)>[
        (answer) => _changed(answer, ephemeral: Uint8List(32)),
        (answer) => _changed(answer, ephemeral: Uint8List(31)),
        (answer) => _changed(answer, ephemeral: _noiseKey.publicKey),
        (answer) => _changed(answer, encryptedStatic: Uint8List(48)),
        (answer) => _changed(answer, encryptedStatic: Uint8List(3)),
        (answer) => _changed(answer, payload: Uint8List(0)),
        (_) => Uint8List(0),
        (_) => Uint8List.fromList([0xff, 1, 2]),
        (_) => ClientHandshake().hello(),
      ]) {
        expect(() => _talk(_good, change: change), _throwsNotWhatsApp);
      }
    });

    test('that has the certificates of a test when the real root counts', () {
      final client = ClientHandshake();
      final key = CurveKeyPair.generate();
      final server = ServerHandshake(
        serverKey: key,
        certificates: _good(key.publicKey),
      );
      expect(
        () => client.finish(
          _frame(server.answer(_hello(client))),
          noiseKey: _noiseKey,
          payload: _payload,
        ),
        _throwsNotWhatsApp,
      );
    });
  });

  test('knows the root key of WhatsApp', () {
    expect(
      [
        for (final byte in whatsAppRootKey)
          byte.toRadixString(16).padLeft(2, '0'),
      ].join(),
      '142375574d0a587166aae71ebe516437c4a28b73e3695c6ce1f7f9545da8ee6b',
    );
  });

  test('cannot be finished twice', () {
    final client = ClientHandshake(rootKey: _root.publicKey);
    void finish() =>
        client.finish(Uint8List(0), noiseKey: _noiseKey, payload: _payload);
    expect(finish, _throwsNotWhatsApp);
    expect(finish, throwsStateError);
  });

  group('a frame', () {
    test('of another connection does not open', () {
      final (_, ours) = _talk(_good);
      final (_, others) = _talk(_good);
      final frame = _frame(others.seal(utf8.encode('x')));
      expect(() => ours.open(frame), throwsA(isA<CryptoFailure>()));
    });

    test('that comes twice makes all later ones useless', () {
      final client = ClientHandshake(rootKey: _root.publicKey);
      final key = CurveKeyPair.generate();
      final server = ServerHandshake(
        serverKey: key,
        certificates: _good(key.publicKey),
      );
      final (finish, ours) = client.finish(
        _frame(server.answer(_hello(client))),
        noiseKey: _noiseKey,
        payload: _payload,
      );
      final (_, _, theirs) = server.accept(_frame(finish));
      final first = _frame(theirs.seal(utf8.encode('one')));
      expect(ours.open(first), utf8.encode('one'));
      expect(() => ours.open(first), throwsA(isA<CryptoFailure>()));
      final next = _frame(theirs.seal(utf8.encode('two')));
      expect(() => ours.open(next), throwsA(isA<CryptoFailure>()));
      expect(() => ours.open(Uint8List(0)), throwsA(isA<CryptoFailure>()));
    });

    test('takes no more than fits', () {
      final (_, ours) = _talk(_good);
      expect(() => ours.seal(Uint8List(maxFrameBytes)), throwsArgumentError);
    });
  });
}
