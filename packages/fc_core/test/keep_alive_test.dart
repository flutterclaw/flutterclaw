import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  const keepAlive = KeepAlive(
    idle: Duration(seconds: 40),
    interval: Duration(seconds: 7),
    probes: 4,
  );

  test('is noticed after the quiet time and all questions', () {
    expect(keepAlive.patience, const Duration(seconds: 68));
  });

  test('the system is told, for sockets of both sides', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final client = await Socket.connect(server.address, server.port);
    addTearDown(client.destroy);
    final other = await accepted;
    addTearDown(other.destroy);
    for (final socket in [client, other]) {
      expect(keepAlive.applyTo(socket), isTrue);
      int option(int level, int name) {
        final value = Uint8List(4);
        socket.getRawOption(RawSocketOption(level, name, value));
        return ByteData.sublistView(value).getInt32(0, Endian.host);
      }

      final tcp = RawSocketOption.levelTcp;
      expect(option(1, 9), 1);
      expect(
        [
          for (final name in const [4, 5, 6, 18]) option(tcp, name),
        ],
        [40, 7, 4, 68000],
      );
    }
  }, testOn: 'linux');

  test('a socket that is gone cannot be watched', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) => socket.destroy());
    final client = await Socket.connect(server.address, server.port);
    client.destroy();
    expect(keepAlive.applyTo(client), isFalse);
  });
}
