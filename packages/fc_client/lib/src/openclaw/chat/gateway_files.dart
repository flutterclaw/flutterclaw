import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/files.dart';
import '../../api/trouble.dart';
import '../../finder/private_sockets.dart';

/// How to ask the gateway for bytes over HTTP.
typedef MediaAccess = ({Uri base, String? bearer, bool isPinned});

/// The pictures and files of a gateway, loaded through its media routes.
///
/// The credential goes to the gateway's own address and nowhere else.
final class GatewayMedia {
  GatewayMedia(this._access, {this._httpClient});

  final Future<MediaAccess> Function() _access;
  final HttpClient Function()? _httpClient;

  /// The HTTP address of a gateway whose socket is at [socket].
  static Uri httpBase(Uri socket) =>
      socket.replace(scheme: socket.scheme == 'wss' ? 'https' : 'http');

  /// Where the bytes named [source] are, as a path below the gateway's address.
  /// Null for an address elsewhere, which is not fetched.
  static String? pathOf(
    String source, {
    required String sessionKey,
    String? agentId,
  }) {
    if (source.startsWith('/api/chat/media/outgoing/')) return source;
    final uri = Uri.tryParse(source);
    if (uri == null || (uri.hasScheme && uri.scheme != 'media')) return null;
    if (source.startsWith('//')) return null;
    final query = Uri(
      queryParameters: {
        'source': source,
        'sessionKey': sessionKey,
        'agentId': ?agentId,
      },
    ).query;
    return '/__openclaw__/assistant-media?$query';
  }

  /// The file an entry names, or null if it cannot be fetched.
  ChatFile? media(ChatMedia media, {required String sessionKey}) {
    final path = pathOf(media.url, sessionKey: sessionKey);
    if (path == null) return null;
    final name = media.fileName ?? _nameOf(media.url);
    return GatewayFile(
      this,
      path,
      id: stableId(media.url),
      name: name,
      mimeType: media.contentType ?? mimeTypeOf(name, media.kind),
      size: media.sizeBytes,
      width: media.width,
      height: media.height,
      duration: switch (media.durationMs) {
        final ms? when ms > 0 => Duration(milliseconds: ms),
        _ => null,
      },
    );
  }

  /// A picture inside a message. [fallbackId] names it if it came inline.
  ChatFile? image(
    ImagePart part, {
    required String sessionKey,
    required String fallbackId,
  }) {
    final mimeType = part.mimeType ?? 'image/png';
    final name = _pictureName(part.name, mimeType);
    if (part.url case final url?) {
      final path = pathOf(url, sessionKey: sessionKey);
      if (path == null) return null;
      return GatewayFile(
        this,
        path,
        id: stableId(url),
        name: name ?? _nameOf(url),
        mimeType: mimeType,
        size: part.sizeBytes,
        width: part.width,
        height: part.height,
      );
    }
    final data = part.data;
    if (data == null) return null;
    return InlineFile(
      data,
      id: fallbackId,
      name: name ?? 'image.${_endingOf(mimeType)}',
      mimeType: mimeType,
      size: data.length * 3 ~/ 4,
    );
  }

  /// A name under which other apps recognize a picture. What it shows can stand
  /// in place of a name, and has no ending then.
  static String? _pictureName(String? name, String mimeType) {
    final clean = name?.replaceAll(RegExp(r'[/\\\x00-\x1f]'), ' ').trim() ?? '';
    if (clean.isEmpty) return null;
    if (mimeTypeOf(clean, null).startsWith('image/')) return clean;
    final short = clean.length > 60 ? clean.substring(0, 60).trim() : clean;
    return '$short.${_endingOf(mimeType)}';
  }

  static String _endingOf(String mimeType) => switch (mimeType) {
    'image/jpeg' => 'jpg',
    'image/svg+xml' => 'svg',
    _ => mimeType.split('/').last,
  };

  /// The bytes at [path], which [pathOf] made. Throws a [Trouble].
  Stream<List<int>> open(String path) async* {
    final access = await _access();
    if (access.isPinned) {
      // The pin is checked by the socket only; trusting any certificate here
      // would hand the credential to whoever answers.
      throw const Trouble(
        TroubleKind.unsupported,
        detail: 'Files need a certificate that this phone trusts',
      );
    }
    final base = access.base;
    final prefix = base.path == '/' ? '' : base.path;
    final relative = Uri.parse(path);
    final url = base.replace(
      path: '$prefix${relative.path}',
      query: relative.hasQuery ? relative.query : null,
    );
    final client = (_httpClient?.call() ?? clientFor(url))
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(url);
      // A redirect must not carry the credential to another host.
      request.followRedirects = false;
      if (access.bearer case final bearer?) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      }
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw Trouble(switch (response.statusCode) {
          HttpStatus.unauthorized ||
          HttpStatus.forbidden => TroubleKind.notAllowed,
          HttpStatus.notFound => TroubleKind.notFound,
          HttpStatus.requestEntityTooLarge => TroubleKind.tooLarge,
          _ => TroubleKind.refusedByMachine,
        }, detail: 'HTTP ${response.statusCode}');
      }
      yield* response;
    } on TlsException {
      throw const Trouble(TroubleKind.certificate);
    } on PublicAddressRefused {
      throw const Trouble(TroubleKind.notEncrypted);
    } on SocketException {
      throw const Trouble(TroubleKind.unreachable);
    } on HttpException {
      throw const Trouble(TroubleKind.unreachable, detail: 'Connection broke');
    } finally {
      client.close(force: true);
    }
  }

  /// [source] without its ticket, which changes with every load.
  static String stableId(String source) {
    final query = source.indexOf('?');
    return source.startsWith('/') && query > 0
        ? source.substring(0, query)
        : source;
  }

  static String _nameOf(String source) {
    final path = stableId(source).split('/');
    // The managed route ends in the size of the picture, not in a name.
    final name = path.last == 'full' && path.length > 1
        ? path[path.length - 2]
        : path.last;
    return name.isEmpty ? 'file' : name;
  }

  static String mimeTypeOf(String name, String? kind) {
    final dot = name.lastIndexOf('.');
    final known = const {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'heic': 'image/heic',
      'pdf': 'application/pdf',
      'txt': 'text/plain',
      'md': 'text/markdown',
      'mp3': 'audio/mpeg',
      'm4a': 'audio/mp4',
      'wav': 'audio/wav',
      'ogg': 'audio/ogg',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
    }[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()];
    return known ??
        switch (kind) {
          'image' => 'image/jpeg',
          'audio' => 'audio/mpeg',
          'video' => 'video/mp4',
          _ => 'application/octet-stream',
        };
  }
}

/// A file that stays on the gateway until it is looked at.
final class GatewayFile extends ChatFile {
  const GatewayFile(
    this._media,
    this.path, {
    required super.id,
    required super.name,
    required super.mimeType,
    super.size,
    super.width,
    super.height,
    super.duration,
  });

  final GatewayMedia _media;
  final String path;

  @override
  Stream<List<int>> open() => _media.open(path);
}

/// A picture that came inside a message.
final class InlineFile extends ChatFile {
  InlineFile(
    this._base64, {
    required super.id,
    required super.name,
    required super.mimeType,
    super.size,
  });

  final String _base64;
  late final Uint8List _bytes = base64Decode(_base64);

  @override
  Stream<List<int>> open() => Stream.value(_bytes);
}
