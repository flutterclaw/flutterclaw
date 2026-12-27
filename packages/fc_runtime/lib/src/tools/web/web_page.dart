import 'dart:convert';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart';

import '../files/content_type.dart';
import '../files/workspace_files.dart' show formatBytes;
import '../net/safe_http.dart';
import '../tool_failure.dart';
import 'html_text.dart';

/// What a URL held, as text.
final class FetchedPage {
  const FetchedPage({
    required this.url,
    required this.title,
    required this.text,
    this.wasCut = false,
  });

  /// After redirects.
  final Uri url;
  final String title;
  final String text;

  /// The page was larger than the download limit.
  final bool wasCut;
}

/// Reads an address written by the model. A missing scheme means HTTPS.
Uri parseWebUrl(String text) {
  final trimmed = text.trim();
  final url = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  if (url == null || url.host.isEmpty) {
    throw ToolFailure('"$trimmed" is not a web address.');
  }
  return url.removeFragment();
}

/// Downloads [url] and turns it into readable text.
Future<FetchedPage> fetchPage(
  SafeHttp http,
  Uri url, {
  required CancelToken cancel,
  int maxBytes = 5 * 1024 * 1024,
}) async {
  final response = await http.send(
    'GET',
    url,
    cancel: cancel,
    headers: const {
      'Accept': 'text/markdown, text/html;q=0.9, text/plain;q=0.8, */*;q=0.5',
      'Accept-Language': 'en-US,en;q=0.8',
    },
  );
  final type = response.mimeType;
  if (!_isReadable(type)) {
    response.discard();
    throw ToolFailure(
      type == 'application/pdf'
          ? 'This is a PDF. web_extract cannot read PDF files; look for the '
                'same text as a web page.'
          : 'This is not a text page but $type. web_extract cannot read it.',
      wasExecuted: true,
    );
  }
  final (:bytes, :wasCut) = await response.read(maxBytes: maxBytes);
  if (!response.isOk) {
    throw ToolFailure(switch (response.status) {
      401 || 403 =>
        'The site does not allow access (${response.status}). It may need a '
            'login or block programs.',
      404 || 410 => 'The page does not exist (${response.status}).',
      429 => 'The site gets too many requests (429). Try again later.',
      _ => 'The site answered with an error (${response.status}).',
    }, wasExecuted: true);
  }
  if (isPdf(bytes)) {
    throw const ToolFailure(
      'This is a PDF. web_extract cannot read PDF files; look for the same '
      'text as a web page.',
      wasExecuted: true,
    );
  }
  if (looksBinary(bytes)) {
    throw ToolFailure(
      'This is not text (${formatBytes(bytes.length)} of binary data).',
      wasExecuted: true,
    );
  }
  final source = decodeText(bytes, response.charset);
  if (type.contains('html') || (type.isEmpty && source.contains('<html'))) {
    final base = response.url;
    // Parsing a long page takes long enough to be felt.
    final page = source.length < 200000
        ? readPage(source, base: base)
        : await cancel.race(Isolate.run(() => readPage(source, base: base)));
    return FetchedPage(
      url: response.url,
      title: page.title,
      text: page.markdown,
      wasCut: wasCut,
    );
  }
  return FetchedPage(
    url: response.url,
    title: '',
    text: type.contains('json') ? _indented(source) : source.trim(),
    wasCut: wasCut,
  );
}

bool _isReadable(String type) =>
    type.isEmpty ||
    type.startsWith('text/') ||
    type.contains('json') ||
    type.contains('xml') ||
    type.contains('javascript') ||
    type.contains('yaml');

String _indented(String source) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(source));
  } on FormatException {
    return source;
  }
}
