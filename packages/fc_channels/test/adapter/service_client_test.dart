import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late ServiceClient client;
  late Future<void> Function(HttpRequest request) handle;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(handle(request)));
    client = ServiceClient();
    addTearDown(() => server.close(force: true));
    addTearDown(client.close);
  });

  Uri url([String path = '/']) =>
      Uri.parse('http://127.0.0.1:${server.port}$path');

  Future<ServiceReply> send({
    String method = 'POST',
    Object? json,
    Map<String, String>? form,
    List<ServiceFile>? files,
    Duration timeout = const Duration(seconds: 5),
    int maxBytes = 1 << 20,
    CancelToken? cancel,
  }) => client.send(
    method,
    url(),
    json: json,
    form: form,
    files: files,
    timeout: timeout,
    maxBytes: maxBytes,
    cancel: cancel ?? CancelToken(),
  );

  Matcher unreachable({required bool mayHaveArrived}) => throwsA(
    isA<ServiceUnreachable>().having(
      (error) => error.mayHaveArrived,
      'mayHaveArrived',
      mayHaveArrived,
    ),
  );

  /// Says nothing. Completes when the client has gone.
  Future<void> Function() silent({String start = ''}) {
    final gone = Completer<void>();
    handle = (request) async {
      await request.drain<void>();
      final socket = await request.response.detachSocket(writeHeaders: false);
      // The client breaks the connection, which is an error for this side.
      socket.done.ignore();
      if (start.isNotEmpty) {
        socket.write('HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\n$start');
      }
      socket.listen(
        (_) {},
        onError: (Object _) {},
        onDone: () {
          socket.destroy();
          gone.complete();
        },
      );
    };
    return () => gone.future.timeout(const Duration(seconds: 3));
  }

  test('gives back every status, with headers and body', () async {
    handle = (request) async {
      expect(request.headers.contentType?.mimeType, 'application/json');
      expect(await utf8.decodeStream(request), '{"text":"hé"}');
      request.response
        ..statusCode = 429
        ..headers.set('Retry-After', '7')
        ..write('{"ok":false}');
      await request.response.close();
    };
    final reply = await send(json: {'text': 'hé'});
    expect(reply.isOk, isFalse);
    expect(reply.status, 429);
    expect(reply.headers['retry-after'], '7');
    expect(reply.json, {'ok': false});
  });

  test('does not follow a redirect, which could carry a token away', () async {
    var count = 0;
    handle = (request) async {
      count++;
      await request.response.redirect(url('/elsewhere'));
    };
    expect((await send(method: 'GET')).status, 302);
    expect(count, 1);
  });

  test('an answer that is not an object is an empty one', () async {
    handle = (request) async {
      request.response.add([0x5b, 0xff, 0x5d]);
      await request.response.close();
    };
    final reply = await send(method: 'GET');
    expect(reply.json, isEmpty);
    expect(reply.text, contains('\ufffd'));
  });

  group('knows whether the request may have arrived', () {
    test('when nobody listens', () async {
      final address = url();
      await server.close(force: true);
      await expectLater(
        client.send('POST', address, cancel: CancelToken()),
        unreachable(mayHaveArrived: false),
      );
    });

    test('when the address makes no sense', () async {
      for (final address in ['ftp://x', '/only/a/path', 'http://']) {
        await expectLater(
          client.send('GET', Uri.parse(address), cancel: CancelToken()),
          unreachable(mayHaveArrived: false),
        );
      }
    });

    test('when a pasted token holds a line break', () async {
      await expectLater(
        client.send(
          'GET',
          url(),
          headers: {'authorization': 'Bearer secret\nvalue'},
          cancel: CancelToken(),
        ),
        throwsA(
          isA<ServiceUnreachable>()
              .having((error) => error.mayHaveArrived, 'arrived', isFalse)
              .having((error) => '$error', 'text', isNot(contains('secret')))
              .having((error) => error.reason, 'reason', contains('token')),
        ),
      );
    });

    test('when no answer comes in time', () async {
      final gone = silent();
      await expectLater(
        send(json: {}, timeout: const Duration(milliseconds: 40)),
        unreachable(mayHaveArrived: true),
      );
      await gone();
    });

    test('when the connection breaks', () async {
      handle = (request) async {
        await request.drain<void>();
        (await request.response.detachSocket(writeHeaders: false)).destroy();
      };
      await expectLater(send(json: {}), unreachable(mayHaveArrived: true));
    });

    test('when the answer stops in the middle', () async {
      final gone = silent(start: 'half');
      await expectLater(
        send(timeout: const Duration(milliseconds: 40)),
        unreachable(mayHaveArrived: true),
      );
      await gone();
    });

    test('and never names the address, which may hold a token', () async {
      final port = server.port;
      await server.close(force: true);
      try {
        await client.send(
          'GET',
          Uri.parse('http://127.0.0.1:$port/bot123:secret/getMe'),
          cancel: CancelToken(),
        );
        fail('It cannot work');
      } on ServiceUnreachable catch (error) {
        expect('$error', isNot(contains('secret')));
      }
    });
  });

  test('an answer that is too long is cut off', () async {
    handle = (request) async {
      request.response.add(Uint8List(2000));
      await request.response.close();
    };
    await expectLater(send(maxBytes: 1999), unreachable(mayHaveArrived: true));
    expect((await send(maxBytes: 2000)).bytes, hasLength(2000));
  });

  group('cancelling closes the connection at once', () {
    test('before the answer', () async {
      final gone = silent();
      final cancel = CancelToken();
      final reply = expectLater(
        send(json: {}, cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      await reply;
      await gone();
    });

    test('in the middle of the answer', () async {
      final gone = silent(start: 'half');
      final cancel = CancelToken();
      final reply = expectLater(
        send(cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      cancel.cancel();
      await reply;
      await gone();
    });

    test('and one that is cancelled already sends nothing', () async {
      var count = 0;
      handle = (request) async => count++;
      final cancel = CancelToken()..cancel();
      await expectLater(
        send(cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      expect(count, 0);
    });
  });

  test('a form is encoded', () async {
    handle = (request) async {
      expect(
        request.headers.contentType?.mimeType,
        'application/x-www-form-urlencoded',
      );
      final body = await utf8.decodeStream(request);
      request.response.write(jsonEncode(Uri.splitQueryString(body)));
      await request.response.close();
    };
    final form = {'a&b': 'c=d é+', 'e': ''};
    expect((await send(form: form)).json, form);
  });

  test('a file name cannot add headers or fields', () async {
    late String body;
    late String type;
    handle = (request) async {
      type = '${request.headers.contentType}';
      body = await utf8.decodeStream(request);
      expect(request.contentLength, utf8.encode(body).length);
      await request.response.close();
    };
    await send(
      form: {'chat_id': '42'},
      files: [
        ServiceFile(
          field: 'document',
          name: 'a"\r\nx-evil: 1\r\n\r\n.txt',
          mimeType: 'text/plain',
          bytes: utf8.encode('line\r\n'),
        ),
      ],
    );
    final boundary = type.split('boundary=').last;
    expect(body, isNot(contains('\r\nx-evil')));
    expect(body.split('\r\n'), [
      '--$boundary',
      'content-disposition: form-data; name="chat_id"',
      '',
      '42',
      '--$boundary',
      'content-disposition: form-data; name="document"; '
          'filename="a___x-evil: 1____.txt"',
      'content-type: text/plain',
      '',
      'line',
      '',
      '--$boundary--',
      '',
    ]);
  });

  group('a download', () {
    Future<int> size({int maxBytes = 1 << 20, CancelToken? cancel}) => client
        .download(url(), maxBytes: maxBytes, cancel: cancel ?? CancelToken())
        .fold(0, (sum, chunk) => sum + chunk.length);

    test('arrives, unless it is too large or missing', () async {
      var status = 200;
      handle = (request) async {
        request.response
          ..statusCode = status
          ..add(Uint8List(3000));
        await request.response.close();
      };
      expect(await size(maxBytes: 3000), 3000);
      await expectLater(
        size(maxBytes: 2999),
        unreachable(mayHaveArrived: true),
      );
      status = 404;
      await expectLater(size(), unreachable(mayHaveArrived: true));
    });

    test('that breaks off fails, it does not just end', () async {
      handle = (request) async {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\nhalf');
        await socket.flush();
        socket.destroy();
      };
      await expectLater(size(), unreachable(mayHaveArrived: true));
    });

    test('that stands still can be cancelled', () async {
      final gone = silent(start: 'half');
      final cancel = CancelToken();
      final started = Completer<void>();
      final done = expectLater(
        client.download(url(), cancel: cancel).forEach((_) {
          if (!started.isCompleted) started.complete();
        }),
        throwsA(isA<CancelledException>()),
      );
      await started.future;
      cancel.cancel();
      await done.timeout(const Duration(seconds: 2));
      await gone();
    });
  });
}
