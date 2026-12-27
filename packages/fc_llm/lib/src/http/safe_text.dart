import 'package:fc_core/fc_core.dart';

final RegExp _invisible = RegExp(
  r'<(script|style|head)\b[^>]*>.*?</\1>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _title = RegExp(
  r'<title[^>]*>(.*?)</title>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _tag = RegExp('<[^>]*>');
final RegExp _blank = RegExp(r'\s+');
final RegExp _html = RegExp(
  r'<!doctype html|<html[\s>]|<head[\s>]|<body[\s>]',
  caseSensitive: false,
);

/// Whether [text] is a web page rather than an answer of an API.
bool looksLikeHtml(String text) =>
    _html.hasMatch(text.length > 1024 ? text.substring(0, 1024) : text);

/// Makes text from a provider fit to be shown and logged: no markup, no
/// credentials, one line, at most [limit] characters.
///
/// [secrets] are the values used in the request. Some providers quote the
/// rejected key, and not every key has a recognisable shape.
String safeText(
  String raw, {
  Iterable<String> secrets = const [],
  int limit = 600,
}) {
  var text = raw;
  for (final secret in secrets) {
    if (secret.length >= 6) text = text.replaceAll(secret, '[redacted]');
  }
  if (looksLikeHtml(text)) {
    final title = _title.firstMatch(text)?[1];
    final body = text.replaceAll(_invisible, ' ').replaceAll(_tag, ' ');
    text = title == null || title.trim().isEmpty ? body : title;
  }
  text = redactSecrets(text.replaceAll(_blank, ' ').trim());
  return text.length <= limit ? text : '${text.substring(0, limit)}…';
}
