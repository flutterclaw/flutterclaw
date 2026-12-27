import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/setup.dart';

/// Uses a certificate made for this run, so that no key is kept in the
/// repository.
void main() {
  late Directory directory;
  late HttpServer server;
  late String fingerprint;
  late Uri url;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('fc_openclaw_tls');
    final certificate = '${directory.path}/cert.pem';
    final key = '${directory.path}/key.pem';
    final made = await Process.run('openssl', [
      ...['req', '-x509', '-newkey', 'ec', '-days', '2', '-nodes'],
      ...['-pkeyopt', 'ec_paramgen_curve:prime256v1'],
      ...['-subj', '/CN=gateway.test', '-keyout', key, '-out', certificate],
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    fingerprint = sha256
        .convert(_derOf(await File(certificate).readAsString()))
        .toString();
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext(withTrustedRoots: false)
        ..useCertificateChain(certificate)
        ..usePrivateKey(key),
    );
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      await socket.addStream(socket);
      await socket.close();
    }, onError: (Object _) {});
    url = Uri(scheme: 'wss', host: '127.0.0.1', port: server.port);
  });

  tearDownAll(() async {
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  const timeout = Duration(seconds: 5);

  test('accepts the certificate with the known fingerprint', () async {
    final socket = await connectToGateway(
      url,
      timeout: timeout,
      tlsFingerprint: fingerprint,
    );
    final echoed = socket.messages.first;
    socket.send('hello');
    expect(await echoed, 'hello');
    await socket.close();
  });

  test('refuses any other certificate', () async {
    for (final other in [null, 'ab' * 32]) {
      await expectLater(
        connectToGateway(url, timeout: timeout, tlsFingerprint: other),
        throwsA(isA<TlsException>()),
      );
    }
  });

  test('a certificate that is not trusted is a problem of its own', () async {
    final bench = await Bench.create();
    final connection = OpenClawConnection(
      target: GatewayTarget(
        addresses: [GatewayAddress.parse('$url')],
        tlsFingerprint: 'ab' * 32,
      ),
      identity: bench.identity,
      client: android,
      profile: const OperatorProfile(),
      tokens: bench.tokens,
      credential: const SharedToken('secret'),
    );
    addTearDown(connection.close);
    connection.start();
    final blocked = await connection.statusChanges
        .firstWhere((s) => s is ConnectionBlocked)
        .timeout(timeout);
    expect((blocked as ConnectionBlocked).problem, isA<UntrustedCertificate>());
  });
}

List<int> _derOf(String pem) => UriData.parse(
  'data:;base64,${pem.split('\n').where((l) => !l.startsWith('-')).join()}',
).contentAsBytes();
