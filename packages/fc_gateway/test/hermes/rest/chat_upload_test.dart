import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/encode/media_paths.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

const String _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// `/api/chat/…-upload`: files that Desktop and the web app send before the
/// prompt they belong to.
void main() {
  late Rest rest;

  setUp(() async => rest = await Rest.open());

  Future<JsonMap> send(String kind, JsonMap body) =>
      rest.ok('POST', '/api/chat/$kind-upload', body: body);

  Future<List<int>> stored(JsonMap answer) async {
    final media = rest.phone.runtime.media;
    final file = MediaPaths.find(media, answer.str('path')!)!;
    return (await media.open(file.blob).toList()).expand((b) => b).toList();
  }

  test('a picture is kept under a path for the prompt', () async {
    final answer = await send('image', {
      'data_url': 'data:image/png;base64,$_pixel',
      'filename': r'C:\pictures\me.png',
    });
    expect(answer['name'], 'me.png');
    expect(answer['mime_type'], 'image/png');
    expect(await stored(answer), base64Decode(_pixel));
  });

  test('a clip is known by its name', () async {
    final answer = await send('media', {
      'data_url': 'data:audio/mpeg;base64,AAAA',
      'filename': 'note.mp3',
    });
    expect(answer['mime_type'], 'audio/mpeg');
  });

  test('a form brings any file', () async {
    final form = latin1.encode(
      '--xx\r\nContent-Disposition: form-data; name="note"\r\n\r\nhi\r\n'
      '--xx\r\nContent-Disposition: form-data; name="file"; '
      'filename="list.txt"\r\nContent-Type: text/plain\r\n\r\n'
      'Milk\r\n\r\nBread\r\n--xx--\r\n',
    );
    final reply = await rest.send(
      'POST',
      '/api/chat/file-upload',
      bytes: form,
      headers: {'content-type': 'multipart/form-data; boundary=xx'},
    );
    final answer = jsonDecode(Rest.text(reply)) as JsonMap;
    expect(answer['name'], 'list.txt');
    expect(utf8.decode(await stored(answer)), 'Milk\r\n\r\nBread');
  });

  test('a picture can come as a form, and clients can ask for that', () async {
    const form = {'content-type': 'multipart/form-data; boundary="xx"'};
    const path = '/api/chat/image-upload';
    final empty = await rest.send(
      'POST',
      path,
      bytes: latin1.encode('--xx--\r\n'),
      headers: form,
    );
    expect(empty.status, 400);
    expect(Rest.text(empty), '{"detail":"Upload needs one file part"}');
    final reply = await rest.send(
      'POST',
      path,
      bytes: [
        ...latin1.encode(
          '--xx\r\nContent-Disposition: form-data; name="file"; '
          'filename="me.png"\r\nContent-Type: image/png\r\n\r\n',
        ),
        ...base64Decode(_pixel),
        ...latin1.encode('\r\n--xx--\r\n'),
      ],
      headers: form,
    );
    final answer = jsonDecode(Rest.text(reply)) as JsonMap;
    expect(await stored(answer), base64Decode(_pixel));
  });

  test('what is no file is refused', () async {
    final wrong = <(String, Object?, int)>[
      ('image', {'data_url': 'data:image/png;base64,AAAA'}, 400),
      ('image', {'data_url': '***'}, 400),
      ('image', <String, Object?>{}, 422),
      ('media', {'data_url': 'data:x/y;base64,AAAA', 'filename': 'a.exe'}, 400),
      ('file', {'data_url': 'x'}, 400),
    ];
    for (final (kind, body, status) in wrong) {
      final path = '/api/chat/$kind-upload';
      final reply = await rest.send('POST', path, body: body);
      expect(reply.status, status, reason: '$kind $body');
    }
  });
}
