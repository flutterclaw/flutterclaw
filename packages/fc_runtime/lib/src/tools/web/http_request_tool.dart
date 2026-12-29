import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../files/content_type.dart';
import '../files/workspace_files.dart' show formatBytes;
import '../net/safe_http.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'web_page.dart';

/// `http_request`: calls to web services.
final class HttpRequestTool extends Tool
    implements HasVariableRisk, NamesTargets, OpensAddresses {
  HttpRequestTool(this._http);

  static const int _maxBytes = 2 * 1024 * 1024;
  static const int _maxBodyLength = 1024 * 1024;

  final SafeHttp _http;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'http_request',
    description:
        'Send an HTTP request to a public web service, such as a JSON API, and '
        'get the status, the headers and the body. For pages to read use '
        'web_extract. Everything but GET and HEAD needs approval.',
    parameters: schema(
      {
        'url': text('The full address, with https://.'),
        'method': oneOf(
          const ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'],
          'The method.',
          fallback: 'GET',
        ),
        'headers': object({}, description: 'Headers as name and value.'),
        'body': text(
          'The body as text. JSON gets the matching Content-Type by itself.',
        ),
        'timeout': integer('Seconds to wait.', min: 1, max: 90, fallback: 30),
      },
      required: ['url'],
    ),
    toolset: 'web',
    risk: ToolRisk.outbound,
    hasUntrustedOutput: true,
    timeout: const Duration(seconds: 130),
  );

  @override
  ToolRisk get lowestRisk => ToolRisk.read;

  static String _methodOf(JsonMap arguments) =>
      (arguments.text('method') ?? 'GET').trim().toUpperCase();

  @override
  ToolRisk riskOf(JsonMap arguments) => switch (_methodOf(arguments)) {
    // A body turns a request to read into one that sends something.
    'GET' || 'HEAD'
        when arguments.text('body') == null &&
            !_headersOf(arguments).keys.any(_isMethodOverride) =>
      ToolRisk.read,
    _ => ToolRisk.outbound,
  };

  /// `X-HTTP-Method-Override` and its variants make some services delete
  /// something in answer to a GET.
  static bool _isMethodOverride(String header) =>
      header.toLowerCase().contains('method');

  static Map<String, String> _headersOf(JsonMap arguments) => {
    for (final MapEntry(:key, :value)
        in (arguments.object('headers') ?? const {}).entries)
      if (value != null) key: '$value',
  };

  @override
  ArgumentNames namesIn(JsonMap arguments) => {
    'url': [namesOfUrl(arguments.str('url') ?? '')],
    'method': [
      [_methodOf(arguments)],
    ],
  };

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => [
    if (riskOf(arguments) == ToolRisk.read)
      if (webUrlIn(arguments.str('url')) case final address?)
        WebRequest(
          address,
          additions: [
            for (final MapEntry(:key, :value) in _headersOf(arguments).entries)
              if (!_isUsual(key, value)) '$key: $value',
          ],
        ),
  ];

  /// Only which kind of answer is wanted, in the words everybody uses. A header
  /// can hold anything else as well.
  static bool _isUsual(String header, String value) =>
      header.trim().toLowerCase() == 'accept' &&
      _usualTypes.contains(value.trim().toLowerCase());

  static const Set<String> _usualTypes = {
    '*/*', 'application/json', 'application/vnd.github+json', //
    'application/xml', 'application/rss+xml', 'application/atom+xml',
    'text/html', 'text/plain', 'text/markdown', 'text/csv', 'text/xml',
  };

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final method = _methodOf(arguments);
    final url = arguments.str('url')?.trim() ?? '';
    // Read exactly as in [run]: what the user approves and what is sent must be
    // the same.
    final target = namesOfUrl(url).firstOrNull;
    final host = target == null ? '' : Uri.parse(target).host;
    final body = arguments.text('body');
    // A lasting permission says "GET", which must not cover what a header makes
    // of it.
    final isLasting =
        host.isNotEmpty && !_headersOf(arguments).keys.any(_isMethodOverride);
    return ToolActionSummary(
      action: [
        '$method ${target ?? url}',
        for (final MapEntry(:key, :value) in _headersOf(arguments).entries)
          '${oneLine(key, 100)}: ${oneLine(value, 500)}',
        if (body != null) '\n${middleCut(body, 4000, say: say)}',
      ].join('\n'),
      explanation: host.isEmpty
          ? say('Sends a request to a server.')
          : say('Sends a request to {host}.', {'host': host}),
      scope: isLasting ? '$method $host' : null,
      scopeLabel: !isLasting
          ? null
          : say('sending {method} requests to {host}', {
              'method': method,
              'host': host,
            }),
      facts: ActionFacts(operation: method, site: host.isEmpty ? null : host),
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final method = _methodOf(arguments);
    final url = parseWebUrl(arguments.requireStr('url'));
    final body = arguments.text('body');
    if (body != null && body.length > _maxBodyLength) {
      throw const ToolFailure('The body is too large.');
    }
    final headers = _headersOf(arguments);
    if (body != null &&
        !headers.keys.any((name) => name.toLowerCase() == 'content-type')) {
      headers['Content-Type'] = _isJson(body)
          ? 'application/json'
          : 'text/plain; charset=utf-8';
    }
    final response = await _http.send(
      method,
      url,
      cancel: context.cancel,
      keepsToSite: context.keepsToSite,
      headers: headers,
      body: body == null ? null : utf8.encode(body),
      timeout: Duration(
        seconds: (arguments.integer('timeout') ?? 30).clamp(1, 90),
      ),
    );
    final (:bytes, :wasCut) = await response.read(maxBytes: _maxBytes);
    final out = StringBuffer('HTTP ${response.status}\n');
    if (response.url != url) out.writeln('url: ${response.url}');
    response.headers.forEach((name, value) {
      if (_shownHeaders.contains(name.toLowerCase())) {
        out.writeln('$name: ${oneLine(value, 300)}');
      }
    });
    if (bytes.isEmpty) {
      out.write('\n(no body)');
    } else if (looksBinary(bytes)) {
      out.write(
        '\n(${formatBytes(bytes.length)} of binary data, not shown. '
        'web_download saves a file.)',
      );
    } else {
      out.write('\n${decodeText(bytes, response.charset)}');
      if (wasCut) out.write('\n\n[The body is longer than 2 MB.]');
    }
    return ToolResult(
      text: out.toString(),
      isError: !response.isOk,
      summary: context.say('{status} from {host}', {
        'status': response.status,
        'host': response.url.host,
      }),
      data: {'status': response.status},
    );
  }

  static bool _isJson(String text) {
    try {
      final value = jsonDecode(text);
      return value is Map || value is List;
    } on FormatException {
      return false;
    }
  }

  static const Set<String> _shownHeaders = {
    'content-type', 'location', 'link', 'etag', 'last-modified', //
    'retry-after', 'x-ratelimit-remaining', 'x-ratelimit-reset', 'date',
  };
}
