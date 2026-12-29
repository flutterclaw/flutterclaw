import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../media/media_net.dart';
import '../proto/message_media.dart';
import '../wire/node.dart';

/// Keeps files like the servers of WhatsApp, which see only encrypted bytes.
final class FakeFiles {
  FakeFiles(this._port);

  final int _port;
  final Map<String, Uint8List> _files = {};
  int _count = 0;

  /// What the next requests get in place of an answer.
  final List<int> refusals = [];

  /// The paths of all requests, with their method.
  final List<String> requests = [];

  /// Where a file is said to be instead, by its path.
  final Map<String, String> redirects = {};

  /// What [places] says, and how often it was asked for.
  String auth = 'let me in';
  int lookups = 0;

  /// How a client reaches this in place of the real servers.
  late final MediaNet net = _FakeNet(_port);

  WaNode places() {
    lookups++;
    return WaNode(
      'media_conn',
      attributes: {'auth': auth, 'ttl': '3600'},
      children: const [
        WaNode('host', attributes: {'hostname': 'one.whatsapp.net'}),
        WaNode('host', attributes: {'hostname': 'two.whatsapp.net'}),
      ],
    );
  }

  /// A file that somebody else brought, as a message has it.
  MediaMessage add(
    MediaKind kind,
    Uint8List content, {
    String mimeType = 'image/jpeg',
    String? caption,
    String? name,
    bool? isVoice,
    int? size,
  }) {
    final key = randomBytes(32);
    final keys = _keysOf(kind, key);
    final sealed = aesCbcEncrypt(
      content,
      keys.sublist(16, 48),
      keys.sublist(0, 16),
    );
    final mac = hmacSha256(keys.sublist(48, 80), [
      ...keys.sublist(0, 16),
      ...sealed,
    ]);
    final file = Uint8List.fromList([...sealed, ...mac.take(10)]);
    final path = '/mms/file-${++_count}?token=1';
    _files[path] = file;
    return MediaMessage(
      kind: kind,
      url: 'https://${MediaNet.usual}$path',
      path: path,
      mimeType: mimeType,
      caption: caption,
      name: name,
      isVoice: isVoice,
      key: key,
      size: size ?? content.length,
      hash: sha256Of(content),
      encryptedHash: sha256Of(file),
    );
  }

  /// What the client uploaded for [media], decrypted and checked.
  Uint8List open(MediaMessage media) {
    final file = _files[media.path]!;
    if (!constantTimeEquals(sha256Of(file), media.encryptedHash!)) {
      throw const FormatException('Another file');
    }
    final keys = _keysOf(media.kind, media.key!);
    final sealed = file.sublist(0, file.length - 10);
    final mac = hmacSha256(keys.sublist(48, 80), [
      ...keys.sublist(0, 16),
      ...sealed,
    ]);
    if (!constantTimeEquals(mac.sublist(0, 10), file.sublist(sealed.length))) {
      throw const FormatException('Wrong MAC');
    }
    return aesCbcDecrypt(sealed, keys.sublist(16, 48), keys.sublist(0, 16));
  }

  /// Changes the byte [at] of a file, from its end when it is negative.
  void damage(MediaMessage media, int at) {
    final file = _files[media.path]!;
    file[at < 0 ? file.length + at : at] ^= 1;
  }

  /// Cuts a file down to [length] bytes.
  void cut(MediaMessage media, int length) =>
      _files[media.path!] = _files[media.path]!.sublist(0, length);

  void remove(MediaMessage media) => _files.remove(media.path);

  Future<void> answer(HttpRequest request) async {
    final response = request.response;
    final path = '${request.uri}';
    requests.add('${request.method} $path');
    final body = Uint8List.fromList(
      await request.expand((part) => part).toList(),
    );
    if (refusals.isNotEmpty) {
      response.statusCode = refusals.removeAt(0);
    } else if (redirects[path] case final other?) {
      response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.locationHeader, other);
    } else if (request.method == 'POST') {
      _take(request, body);
    } else if (_files[path] case final file?) {
      response.add(file);
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }

  void _take(HttpRequest request, Uint8List file) {
    if (request.uri.queryParameters['auth'] != auth) {
      request.response.statusCode = HttpStatus.unauthorized;
      return;
    }
    final name = base64Url.encode(sha256Of(file)).replaceAll('=', '');
    if (request.uri.pathSegments.last != name) {
      request.response.statusCode = HttpStatus.badRequest;
      return;
    }
    final path = '/mms/$name';
    _files[path] = file;
    request.response.write(
      jsonEncode({
        'url': 'https://${MediaNet.usual}$path',
        'direct_path': path,
      }),
    );
  }

  static Uint8List _keysOf(MediaKind kind, Uint8List key) => hkdf(
    key,
    length: 112,
    info: switch (kind) {
      MediaKind.image || MediaKind.sticker => 'WhatsApp Image Keys',
      MediaKind.video => 'WhatsApp Video Keys',
      MediaKind.audio => 'WhatsApp Audio Keys',
      MediaKind.document => 'WhatsApp Document Keys',
    },
  );
}

/// Follows the rules of the real one, and then goes to this machine.
final class _FakeNet extends MediaNet {
  const _FakeNet(this._port);

  final int _port;

  @override
  Uri? place(String host, String path) {
    if (super.place(host, path) == null) return null;
    return Uri.parse('http://127.0.0.1:$_port$path');
  }

  @override
  bool mayAsk(Uri uri) =>
      super.mayAsk(uri) || uri.host == '127.0.0.1' && uri.port == _port;
}
