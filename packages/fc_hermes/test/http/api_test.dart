import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_site.dart';

void main() {
  late FakeSite site;
  late HermesRemote remote;

  setUp(() async {
    site = await FakeSite.start();
    remote = HermesRemote(
      address: site.address,
      credentials: MemoryCredentialStore(const AccessKeyCredentials('key')),
      identity: const HermesClientIdentity(version: '2.0.0'),
    );
  });
  tearDown(() async {
    await remote.close();
    await site.close();
  });

  void answer(String route, Object? json, {int status = 200}) =>
      site.routes[route] = (request, _) =>
          FakeSite.reply(request, json, status: status);

  test('errors carry the reason of the server', () async {
    for (final (body, reason, message) in [
      ({'detail': 'revision_conflict'}, 'revision_conflict', null),
      ({'detail': 'Session not found'}, null, 'Session not found'),
      (
        {
          'detail': {'error': 'too_big', 'message': 'Too big'},
        },
        'too_big',
        'Too big',
      ),
      (
        {
          'detail': [
            {'msg': 'field required'},
          ],
        },
        null,
        'field required',
      ),
    ]) {
      answer('GET /api/auth/me', body, status: 409);
      await expectLater(
        remote.api.settings.me(),
        throwsA(
          isA<HermesApiError>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.reason, 'reason', reason)
              .having((e) => e.message, 'message', message ?? isNotEmpty),
        ),
      );
    }
  });

  test('an endpoint the server lacks is unsupported', () async {
    await expectLater(
      remote.api.sessions.sidebar(),
      throwsA(isA<HermesUnsupported>()),
    );
  });

  test('a proxy that answers for the server is not an API error', () async {
    site.routes['GET /api/auth/me'] = (request, _) async {
      request.response
        ..statusCode = 502
        ..headers.contentType = ContentType.html
        ..write('<html>Bad gateway</html>');
      await request.response.close();
    };
    await expectLater(
      remote.api.settings.me(),
      throwsA(
        isA<HermesFailure>().having(
          (f) => f.kind,
          'kind',
          HermesFailureKind.serverBusy,
        ),
      ),
    );
  });

  test('a page that answers for the server does not count as done', () async {
    site.routes['DELETE /api/cron/jobs/j1'] = (request, _) async {
      request.response
        ..headers.contentType = ContentType.html
        ..write('<html>Sign in to this Wi-Fi</html>');
      await request.response.close();
    };
    await expectLater(
      remote.api.jobs.delete('j1'),
      throwsA(
        isA<HermesFailure>().having(
          (f) => f.kind,
          'kind',
          HermesFailureKind.wrongAddress,
        ),
      ),
    );
  });

  test('the sidebar is not sent twice', () async {
    site.routes['GET /api/profiles/sessions/sidebar'] = (request, seen) async {
      if (seen.headers['if-none-match'] == '"v1"') {
        request.response.statusCode = 304;
        await request.response.close();
        return;
      }
      await FakeSite.reply(
        request,
        {
          'recents': {
            'sessions': [
              {'id': 's1'},
            ],
          },
          'cron': {'error': 'locked'},
        },
        headers: {'etag': '"v1"'},
      );
    };
    final sidebar = (await remote.api.sessions.sidebar())!;
    expect(sidebar.recents!.single.id, 's1');
    expect(sidebar.jobs, isNull, reason: 'A failed read is not an empty list');
    expect(await remote.api.sessions.sidebar(etag: sidebar.etag), isNull);
  });

  test('an edit is repeated with the new revision, a deletion not', () async {
    var revision = 1;
    site.routes['GET /api/sessions/a%2Fb/mutation-snapshot'] = (request, _) =>
        FakeSite.reply(request, {
          'runtime_revision': revision++,
          'runtime_generation': 0,
        });
    final sent = <JsonMap>[];
    site.routes['PATCH /api/sessions/a%2Fb'] = (request, seen) {
      final body = tryDecodeJsonObject(utf8.decode(seen.body))!;
      sent.add(body);
      return body['expected_revision'] == 1
          ? FakeSite.reply(request, {
              'detail': {'reason': 'revision_conflict'},
            }, status: 409)
          : FakeSite.reply(request, {'session_id': 'a/b', 'revision': 3});
    };
    answer('DELETE /api/sessions/a%2Fb', {
      'detail': {'reason': 'revision_conflict'},
    }, status: 409);
    final done = await remote.api.sessions.edit('a/b', title: 'New');
    expect(done.revision, 3);
    expect(sent.map((body) => body['expected_revision']), [1, 2]);
    expect(sent.first['request_id'], sent.last['request_id']);
    await expectLater(
      remote.api.sessions.delete('a/b'),
      throwsA(isA<HermesApiError>()),
    );
    expect(site.paths.where((path) => path.startsWith('DELETE')), hasLength(1));
  });

  test('a folder that cannot be read is an error despite status 200', () async {
    answer('GET /api/fs/list', {'entries': <Object>[], 'error': 'ENOENT'});
    await expectLater(
      remote.api.files.list('/missing'),
      throwsA(
        isA<HermesApiError>().having((e) => e.isNotFound, 'missing', isTrue),
      ),
    );
  });

  test('uploads stream as a form with the exact length', () async {
    site.routes['POST /api/chat/file-upload'] = (request, _) =>
        FakeSite.reply(request, {'path': '/data/f', 'staged_upload': 'token'});
    const size = 300000;
    final parts = [List.filled(100000, 65), List.filled(200000, 66)];
    final stored = await remote.api.files.uploadFile(
      filename: 'a "b"\r\n.txt',
      content: Stream.fromIterable(parts),
      length: size,
      mimeType: 'text/plain',
      profile: 'work',
    );
    expect(stored.path, '/data/f');
    expect(stored.stagedUpload, 'token');
    final seen = site.seen.single;
    expect(seen.uri.queryParameters, {'profile': 'work'});
    expect(seen.headers['content-length'], '${seen.body.length}');
    final text = latin1.decode(seen.body);
    expect(text, contains('filename="a %22b%22%0D%0A.txt"'));
    expect('A'.allMatches(text).length, greaterThanOrEqualTo(100000));
    expect(seen.headers['x-hermes-session-token'], 'key');
  });

  test('downloads arrive while they are read, and can be stopped', () async {
    final gate = Completer<void>();
    site.routes['GET /api/fs/download'] = (request, _) async {
      request.response
        ..bufferOutput = false
        ..contentLength = 6
        ..add([1, 2, 3]);
      await request.response.flush();
      await gate.future;
      try {
        request.response.add([4, 5, 6]);
        await request.response.close();
      } on Object {
        // The client has gone, as intended.
      }
    };
    final token = CancelToken();
    final download = await remote.api.files.download(
      r'C:\x\report.pdf',
      cancel: token,
    );
    expect(download.name, 'report.pdf');
    expect(download.length, 6);
    final received = <int>[];
    final ended = expectLater(
      download.content.map((part) {
        received.addAll(part);
        token.cancel();
        return part;
      }).drain<void>(),
      throwsA(anything),
    );
    await ended;
    gate.complete();
    expect(received, [1, 2, 3]);
  });

  test('a failed download says why', () async {
    answer('GET /api/fs/download', {'detail': 'File not found'}, status: 404);
    await expectLater(
      remote.api.files.download('/x'),
      throwsA(isA<HermesApiError>().having((e) => e.status, 'status', 404)),
    );
  });
}
