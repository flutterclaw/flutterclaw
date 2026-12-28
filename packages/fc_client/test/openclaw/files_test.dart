import 'dart:convert';

import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/openclaw/chat/gateway_files.dart';
import 'package:test/test.dart';

import '../finder/stand.dart';

void main() {
  test(
    'a certificate the user accepted counts for files too, and only that',
    () async {
      final certificates = await Certificates.make();
      addTearDown(certificates.delete);
      final fingerprint = await certificates.fingerprintOf('stranger');
      Future<Stand> open(String certificate) => Stand.open(
        (request) => answer(request, 200, 'a picture'),
        tls: certificates.server(certificate),
      );
      final gateway = await open('stranger');
      final somebodyElse = await open('trusted');
      Stream<List<int>> fileOf(Stand stand) => GatewayMedia(
        () async => (
          base: Uri.https('127.0.0.1:${stand.port}'),
          bearer: 'sesame',
          tlsFingerprint: fingerprint,
        ),
      ).open('/api/chat/media/outgoing/tea');

      expect(await utf8.decodeStream(fileOf(gateway)), 'a picture');
      expect(gateway.seen.single.all, contains('Bearer sesame'));
      await expectLater(
        fileOf(somebodyElse).drain<void>(),
        throwsA(
          isA<Trouble>().having(
            (trouble) => trouble.kind,
            'kind',
            TroubleKind.certificate,
          ),
        ),
      );
      expect(somebodyElse.seen, isEmpty);
    },
  );
}
