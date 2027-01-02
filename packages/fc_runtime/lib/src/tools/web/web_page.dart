import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../files/content_type.dart';
import '../files/workspace_files.dart' show formatBytes;
import '../killable_work.dart';
import '../net/safe_http.dart';
import '../pipeline/json_limits.dart';
import '../tool_failure.dart';
import 'html_noise.dart';
import 'html_text.dart';
import 'web_region.dart';
import 'web_text.dart';

/// The [ToolFailure.problem] of a page that the site does not give to a program,
/// or not now.
const String blockedPage = 'blocked';

/// What a URL held, as text.
final class FetchedPage {
  const FetchedPage({
    required this.url,
    required this.title,
    required this.text,
    this.wasCut = false,
    this.sizes,
  });

  /// After redirects.
  final Uri url;
  final String title;
  final String text;

  /// The page was larger than the download limit.
  final bool wasCut;

  /// Only of HTML, where scripts may show more than what is in [text].
  final PageSizes? sizes;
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

/// The address in [text] as [parseWebUrl] reads it, or null.
Uri? webUrlIn(String? text) {
  if (text == null) return null;
  try {
    return parseWebUrl(text);
  } on ToolFailure {
    return null;
  }
}

/// The spelling of an address for rules of the user, or none when it is not one.
List<String> namesOfUrl(String text) {
  final url = webUrlIn(text);
  if (url == null) return const [];
  // `evil.example.` is the same host as `evil.example`.
  final host = url.host.replaceFirst(RegExp(r'\.$'), '');
  return ['${url.replace(host: host)}'];
}

/// Downloads [url] and turns it into readable text.
Future<FetchedPage> fetchPage(
  SafeHttp http,
  Uri url, {
  required CancelToken cancel,
  int maxBytes = 5 * 1024 * 1024,
  bool keepsToSite = false,
  Reach reach = const PublicReach(),
  WebRegion region = WebRegion.unknown,
}) async {
  final response = await http.send(
    'GET',
    url,
    cancel: cancel,
    keepsToSite: keepsToSite,
    reach: reach,
    headers: pageHeaders(region.acceptLanguage),
  );
  return pageOf(response, cancel: cancel, maxBytes: maxBytes);
}

/// What a request for a page asks for. Many sites have one address for all their
/// languages.
Map<String, String> pageHeaders(String acceptLanguage) => {
  'Accept': 'text/markdown, text/html;q=0.9, text/plain;q=0.8, */*;q=0.5',
  'Accept-Language': acceptLanguage,
};

/// What sites answer that look for a person, or for a login.
const Set<int> _blocking = {401, 403, 429, 451, 503};

/// The version of what [pageOf] makes of a page. It rises with a release in which
/// the same page gets another text, because routines compare that text with the
/// one they saw last.
const int pageReader = 1;

/// The readable text of [response].
Future<FetchedPage> pageOf(
  SafeHttpResponse response, {
  required CancelToken cancel,
  int maxBytes = 5 * 1024 * 1024,
}) async {
  final type = response.mimeType;
  if (!_isReadable(type)) {
    response.discard();
    throw ToolFailure(
      type == 'application/pdf'
          ? _isPdfWords
          : 'This is not a text page but $type. web_extract cannot read it. '
                'web_download saves it as a file.',
      wasExecuted: true,
    );
  }
  final (:bytes, :wasCut) = await response.read(maxBytes: maxBytes);
  if (!response.isOk) {
    throw ToolFailure(
      switch (response.status) {
        401 || 403 =>
          'The site does not allow access (${response.status}). It may need a '
              'login or block programs.',
        404 || 410 => 'The page does not exist (${response.status}).',
        429 => 'The site gets too many requests (429). Try again later.',
        _ => 'The site answered with an error (${response.status}).',
      },
      wasExecuted: true,
      problem: _blocking.contains(response.status) ? blockedPage : null,
    );
  }
  if (isPdf(bytes)) {
    throw const ToolFailure(_isPdfWords, wasExecuted: true);
  }
  final source = webText(bytes, type: type, charset: response.charset);
  if (source == null) {
    throw ToolFailure(
      'This is not text (${formatBytes(bytes.length)} of binary data).',
      wasExecuted: true,
    );
  }
  if (type.contains('html') || (type.isEmpty && source.contains('<html'))) {
    final page = await _read((html: source, base: response.url), cancel);
    return FetchedPage(
      url: response.url,
      title: page.title,
      text: page.markdown,
      wasCut: wasCut,
      sizes: page.sizes,
    );
  }
  return FetchedPage(
    url: response.url,
    title: '',
    text: type.contains('json') ? _indented(source) : source.trim(),
    wasCut: wasCut,
  );
}

const String _isPdfWords =
    'This is a PDF, which web_extract cannot read. Where there is the tool pdf, '
    'give it this url. Otherwise web_download saves the file.';

/// Longer than any page a person made takes on an old phone.
const Duration _maxReadingTime = Duration(seconds: 20);

Future<PageText> _read(PageSource source, CancelToken cancel) async {
  try {
    return await runKillable(
      readPage,
      source,
      cancel: cancel,
      timeLimit: _maxReadingTime,
    );
  } on TimeoutException {
    throw const ToolFailure(
      'The page is too complicated to read.',
      wasExecuted: true,
    );
  } on IsolateWorkFailed {
    throw const ToolFailure('The page could not be read.', wasExecuted: true);
  }
}

bool _isReadable(String type) =>
    type.isEmpty ||
    type.startsWith('text/') ||
    type.contains('json') ||
    type.contains('xml') ||
    type.contains('javascript') ||
    type.contains('yaml');

/// JSON with line breaks, which make it readable in pages. Long or deeply
/// nested data is left alone, because its indentation could outgrow it.
String _indented(String source) {
  if (source.length > 1000000) return source;
  try {
    final value = jsonDecode(source);
    if (jsonProblem(value, maxDepth: 30) != null) return source;
    return const JsonEncoder.withIndent('  ').convert(value);
  } on FormatException {
    return source;
  }
}
