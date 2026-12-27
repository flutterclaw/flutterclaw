import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A response as it came over the wire.
final class RawReply {
  RawReply(this.status, this.headers, this.body);

  final int status;

  /// Lowercase names.
  final Map<String, String> headers;
  final String body;

  Object? get json => jsonDecode(body);
}

/// Sends a request and reads until the server closes the connection.
///
/// `dart:io`'s client corrects what it sends, and the server has to cope with
/// clients that do not. [rest] follows the headers without being announced;
/// with [keepsOpen] the client is not done sending.
Future<RawReply> rawHttp(
  int port, {
  String method = 'GET',
  String path = '/',
  Map<String, String> headers = const {},
  String body = '',
  String rest = '',
  String version = '1.1',
  bool sendsHost = true,
  bool keepsOpen = false,
}) async {
  final socket = await Socket.connect('127.0.0.1', port);
  socket.write(
    '$method $path HTTP/$version\r\n'
    '${sendsHost && !headers.containsKey('Host') ? 'Host: 127.0.0.1:$port\r\n' : ''}'
    '${[for (final e in headers.entries) '${e.key}: ${e.value}\r\n'].join()}'
    '${body.isEmpty ? '' : 'Content-Length: ${utf8.encode(body).length}\r\n'}'
    '${headers.containsKey('Connection') || keepsOpen ? '' : 'Connection: close\r\n'}\r\n$body$rest',
  );
  final bytes = BytesBuilder(copy: false);
  final done = Completer<void>();
  socket.listen(
    (chunk) {
      bytes.add(chunk);
      // An upgrade that went through leaves the connection open.
      if (utf8
          .decode(bytes.toBytes(), allowMalformed: true)
          .startsWith('HTTP/1.1 101')) {
        socket.destroy();
        if (!done.isCompleted) done.complete();
      }
    },
    onDone: () => done.isCompleted ? null : done.complete(),
    onError: (Object _) => done.isCompleted ? null : done.complete(),
  );
  await done.future.timeout(const Duration(seconds: 10));
  socket.destroy();
  final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
  if (text.isEmpty) return RawReply(0, const {}, '');
  final end = text.indexOf('\r\n\r\n');
  final lines = text.substring(0, end).split('\r\n');
  final parsed = <String, String>{};
  for (final line in lines.skip(1)) {
    final colon = line.indexOf(':');
    parsed[line.substring(0, colon).toLowerCase()] = line
        .substring(colon + 1)
        .trim();
  }
  return RawReply(
    int.parse(lines.first.split(' ')[1]),
    parsed,
    text.substring(end + 4),
  );
}
