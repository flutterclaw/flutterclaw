import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// A provider's refusal, reduced to what decides the reaction.
///
/// Providers wrap errors in half a dozen shapes, send some of them with status
/// 200 inside a stream, and aggregators nest the original one level deeper.
@immutable
final class ProviderError {
  const ProviderError({
    required this.message,
    this.status,
    this.code = '',
    this.type = '',
    this.body = const {},
    this.headers = const {},
  });

  /// Reads the body of an unsuccessful response.
  factory ProviderError.fromResponse(
    int status,
    Map<String, String> rawHeaders,
    String text,
  ) {
    final headers = {
      ...rawHeaders,
      // AWS names the exception in a header, with a URL after the colon.
      if (rawHeaders['x-amzn-errortype'] case final String name)
        'x-amzn-errortype': name.split(':').first,
    };
    final json = _decode(text);
    if (json == null) {
      return ProviderError(message: text, status: status, headers: headers);
    }
    final error = ProviderError.fromJson(json, headers: headers);
    return ProviderError(
      message: error.message.isEmpty ? text : error.message,
      status: status,
      code: error.code,
      type: error.type,
      body: json,
      headers: headers,
    );
  }

  /// Reads an error object found in a stream or in a body.
  factory ProviderError.fromJson(
    JsonMap json, {
    Map<String, String> headers = const {},
  }) {
    final inner = json.object('error');
    final error = inner ?? json;
    final rawCode = error['code'] ?? error['status'] ?? error['__type'];
    final number = error.integer('code') ?? error.integer('status_code');
    final code = rawCode is String && int.tryParse(rawCode) == null
        ? rawCode
        : error.str('status') ?? '';
    return ProviderError(
      message: _message(json, error),
      status: number != null && number >= 400 && number < 600 ? number : null,
      code: code.split('#').last.trim(),
      type: error.str('type') ?? headers['x-amzn-errortype'] ?? '',
      body: json,
      headers: headers,
    );
  }

  final int? status;

  /// The structured code as written, or empty.
  final String code;
  final String type;

  /// As the provider wrote it: neither shortened nor redacted.
  final String message;
  final JsonMap body;
  final Map<String, String> headers;

  JsonMap get error => body.object('error') ?? body;

  JsonMap get metadata => error.object('metadata') ?? const {};

  /// The codes that can name a limit, in lower case. Anthropic has a second one
  /// in the details.
  Set<String> get codes => {
    code.toLowerCase(),
    type.toLowerCase(),
    (error.object('details')?.str('error_code') ?? '').toLowerCase(),
  };

  /// Set when an aggregator relays a refusal of the provider behind it.
  String? get upstreamProvider => metadata.text('provider_name');

  /// Everything readable, in lower case, for matching.
  String get haystack => [
    message,
    metadata.text('raw') ?? '',
  ].where((part) => part.isNotEmpty).join(' ').toLowerCase();
}

JsonMap? _decode(String text) {
  try {
    // Google wraps errors of streaming calls in a list.
    return switch (jsonDecode(text)) {
      [final Object first, ...] => asJsonMap(first),
      final other => asJsonMap(other),
    };
  } on FormatException {
    return null;
  }
}

/// One validation error of FastAPI. About a field that should not be there, or
/// that has a value it may not have, only its place says which one it is.
String? _complaint(JsonMap? item) {
  final text = item?.text('msg');
  return const {'extra_forbidden', 'literal_error'}.contains(item?.str('type'))
      ? '$text: ${item!.list('loc').join('.')}'
      : text;
}

String _message(JsonMap json, JsonMap error) {
  for (final candidate in [
    error['message'],
    error['Message'],
    json['error'],
    error['detail'],
    json['message'],
    json['errors'],
  ]) {
    switch (candidate) {
      case final String text when text.trim().isNotEmpty:
        return text;
      case final List<Object?> items when items.isNotEmpty:
        // FastAPI validation errors and lists of messages.
        final parts = [
          for (final item in items)
            if (item is String) item else _complaint(asJsonMap(item)),
        ].nonNulls;
        return parts.isEmpty ? jsonEncode(items) : parts.join('; ');
    }
  }
  return '';
}
