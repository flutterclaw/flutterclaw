import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

/// How much of the file is read. It has some hundred kilobytes.
const int _longestFile = 8 << 20;

/// The version that the page of WhatsApp Web loads today. Null when it does not say so,
/// and an exception when it cannot be asked now.
Future<int?> readRevision(CancelToken cancel) async {
  final client = HttpClient()
    // Other programs than a browser get a page that says so.
    ..userAgent =
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 '
        'Safari/537.36'
    ..connectionTimeout = const Duration(seconds: 15);
  final remove = cancel.onCancel((_) => client.close(force: true));
  try {
    return await _read(client).timeout(const Duration(seconds: 30));
  } finally {
    remove();
    client.close(force: true);
  }
}

Future<int?> _read(HttpClient client) async {
  final request = await client.getUrl(
    Uri.parse('https://web.whatsapp.com/sw.js'),
  );
  request
    ..followRedirects = false
    ..headers.set('sec-fetch-site', 'none');
  final response = await request.close();
  final status = response.statusCode;
  if (status == HttpStatus.tooManyRequests || status >= 500) {
    throw HttpException('The page is not there now ($status)');
  }
  if (status != HttpStatus.ok) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final part in response) {
    bytes.add(part);
    if (bytes.length > _longestFile) return null;
  }
  return revisionIn(latin1.decode(bytes.takeBytes()));
}

/// The number in the text of the file, which has it in a text inside a text.
int? revisionIn(String file) {
  final match = RegExp(r'client_revision\\*"\s*:\s*([0-9]{6,12})\b')
      .firstMatch(file);
  return match == null ? null : int.parse(match[1]!);
}
