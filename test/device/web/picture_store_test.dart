import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart' show SafeHttp, SafeHttpException;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/picture_store.dart';

void main() {
  late Directory folder;
  late HttpServer site;
  late SafeHttp http;
  final asked = <HttpRequest>[];

  setUp(() async {
    asked.clear();
    folder = await Directory.systemTemp.createTemp('pictures');
    site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    site.listen((request) {
      asked.add(request);
      final response = request.response;
      switch (request.uri.path) {
        case '/page':
          response.headers.contentType = ContentType.html;
          response.write('<p>Not a picture</p>');
        case '/gone.png':
          response.statusCode = 404;
        case final path:
          response.headers
            ..contentType = ContentType('image', 'png')
            ..add('set-cookie', 'who=you');
          response.add(List.filled(path.length * 100, 7));
      }
      response.close().ignore();
    });
    http = SafeHttp(isPublic: (_) => true);
    addTearDown(() async {
      http.close();
      await site.close(force: true);
      await folder.delete(recursive: true);
    });
  });

  Uri at(String path) => Uri.parse('http://127.0.0.1:${site.port}$path');
  PictureStore store({int most = 1 << 20, int all = 1 << 20}) => PictureStore(
    Directory('${folder.path}/kept'),
    http: http,
    maxBytes: most,
    maxFolderBytes: all,
  );

  test('a picture is fetched once, without cookies', () async {
    final first = store();
    final both = await Future.wait([
      first.read(at('/a.png')),
      first.read(at('/a.png')),
    ]);
    expect(both.last, hasLength(600));
    await first.read(at('/b.png'));
    // Also after a new start of the app.
    expect(await store().read(at('/a.png')), both.first);
    expect(asked.map((one) => one.uri.path), ['/a.png', '/b.png']);
    expect(asked.expand((one) => one.cookies), isEmpty);
    await first.clear();
    await first.read(at('/a.png'));
    expect(asked, hasLength(3));
  });

  test('nothing else is kept, and it is tried again', () async {
    final pictures = store(most: 700);
    for (final path in ['/page', '/gone.png', '/too_long.png']) {
      await expectLater(
        pictures.read(at(path)),
        throwsA(isA<SafeHttpException>()),
        reason: path,
      );
    }
    expect(Directory('${folder.path}/kept').existsSync(), isFalse);
    await expectLater(pictures.read(at('/page')), throwsException);
    expect(asked, hasLength(4));
  });

  test('the home network is not reached', () async {
    final pictures = PictureStore(Directory('${folder.path}/kept'));
    await expectLater(
      pictures.read(at('/a.png')),
      throwsA(isA<SafeHttpException>()),
    );
    expect(asked, isEmpty);
  });

  test('the ones nobody looked at for longest go first', () async {
    final pictures = store(all: 1500);
    for (final path in ['/a.png', '/b.png']) {
      await pictures.read(at(path));
    }
    final kept = Directory('${folder.path}/kept').listSync().cast<File>();
    for (final file in kept) {
      file.setLastModifiedSync(DateTime(2026));
    }
    await pictures.read(at('/b.png'));
    await pictures.read(at('/c.png'));
    await pictures.read(at('/b.png'));
    expect(asked, hasLength(3));
    await pictures.read(at('/a.png'));
    expect(asked, hasLength(4));
  });
}
