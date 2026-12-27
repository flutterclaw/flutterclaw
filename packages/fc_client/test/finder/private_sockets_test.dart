import 'dart:io';

import 'package:fc_client/src/finder/private_sockets.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'stand.dart';

void main() {
  test('nothing is sent when a name leads to the internet', () async {
    final stand = await Stand.open((request) => answer(request, 200, 'hello'));
    final url = Uri.parse('http://localhost:${stand.port}/x?token=secret');
    final asked = <InternetAddress>[];
    final client = clientFor(
      url,
      isPrivate: (address) {
        asked.add(address);
        return false;
      },
    );
    addTearDown(() => client.close(force: true));

    await expectLater(client.getUrl(url), throwsA(isA<PublicAddressRefused>()));
    await expectLater(
      openWebSocket(url.replace(scheme: 'ws'), client: client),
      throwsA(isA<PublicAddressRefused>()),
    );

    expect(asked, hasLength(2));
    expect(stand.seen, isEmpty);
  });

  test('at home it connects as any other client', () async {
    final stand = await Stand.open(openClaw);
    final url = Uri.parse('ws://127.0.0.1:${stand.port}/');

    final socket = await connectSafely(
      url,
      timeout: const Duration(seconds: 5),
    );
    expect(await socket.messages.first, contains('connect.challenge'));
    await socket.close();
  });

  test('a refused connection stays what it is', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final url = Uri.parse('http://127.0.0.1:${server.port}/');
    await server.close();
    final client = clientFor(url);
    addTearDown(() => client.close(force: true));

    await expectLater(
      client.getUrl(url),
      throwsA(
        isA<SocketException>()
            .having((e) => e, 'error', isNot(isA<PublicAddressRefused>()))
            .having((e) => e.osError?.errorCode, 'code', 111),
      ),
    );
  });
}
