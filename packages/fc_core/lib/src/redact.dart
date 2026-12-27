/// Removes credentials from text that is about to be logged, shown in a
/// diagnostic or returned to a model.
///
/// This is a safety net, not a licence to log secrets: code that knows a value
/// is secret must not pass it to a logger in the first place.
String redactSecrets(String text) {
  var out = text;
  for (final (pattern, replace) in _rules) {
    out = out.replaceAllMapped(pattern, replace);
  }
  return out;
}

String _keepPrefix(Match m) => '${m[1]}[redacted]';

final List<(RegExp, String Function(Match))> _rules = [
  // URLs with credentials in the query string.
  (
    RegExp(
      r'([?&](?:token|ticket|key|api_key|apikey|access_token|refresh_token|'
      r'client_secret|secret|password|signature|sig|code)=)[^&\s"#]+',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // user:password@host
  (RegExp(r'(://[^/\s:@]+:)[^@\s/]+(?=@)'), _keepPrefix),
  (
    RegExp(
      r'(\b(?:bearer|basic)\s+)[A-Za-z0-9._~+/=-]{8,}',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  (
    RegExp(
      r'''(["']?(?:authorization|x-api-key|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|password|bot[_-]?token)["']?\s*[:=]\s*["']?)(?!\[redacted\]|bearer\b|basic\b)[^\s"',}]{6,}''',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // Well-known token shapes, wherever they appear.
  (
    RegExp(
      r'\b(?:sk-[A-Za-z0-9_-]{12,}|xox[abprs]-[A-Za-z0-9-]{10,}|xapp-[A-Za-z0-9-]{10,}|'
      r'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AIza[0-9A-Za-z_-]{30,}|'
      r'AKIA[0-9A-Z]{16}|gsk_[A-Za-z0-9]{20,}|'
      // Our own: access keys, access and refresh tokens of the gateway.
      r'fc(?:gw|at|rt)_[A-Za-z0-9_-]{20,})',
    ),
    (_) => '[redacted]',
  ),
  // Telegram bot tokens, which sit in the URL path right after "bot".
  (RegExp(r'(?<!\d)\d{8,10}:AA[A-Za-z0-9_-]{30,}'), (_) => '[redacted]'),
];
