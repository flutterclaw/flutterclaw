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

/// What may be written down about [error]: no credentials, and nothing that the
/// user or an agent has said.
///
/// Text that could not be read and rows that could not be written are repeated
/// by the errors about them, so only what they say about the reason is kept.
String errorOutline(Object error) {
  final text = '$error'.split('\n  Causing statement').first;
  return redactSecrets(switch (error) {
    FormatException(:final message) => 'FormatException: $message',
    _ when text.startsWith('FormatException') => text.split('\n').first,
    _ => text,
  });
}

String _keepPrefix(Match m) => '${m[1]}[redacted]';

final List<(RegExp, String Function(Match))> _rules = [
  // URLs with credentials in the query string. Three stars are one that the app
  // has hidden.
  (
    RegExp(
      r'([?&](?:token|ticket|key|api_key|apikey|access_token|refresh_token|'
      r'client_secret|secret|password|signature|sig|code)=)'
      r'(?!\*{3}(?:[&\s"#]|$))[^&\s"#]+',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // user:password@host
  (RegExp(r'(://[^/\s:@]+:)(?!\*{3}@)[^@\s/]+(?=@)'), _keepPrefix),
  (
    RegExp(
      r'(\b(?:bearer|basic)\s+)[A-Za-z0-9._~+/=-]{8,}',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // Only in an address do & and # end the value, and so the stars.
  (
    RegExp(
      r'''(["']?(?:authorization|x-api-key|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|password|bot[_-]?token)["']?\s*[:=]\s*["']?)(?!\[redacted\]|\*{3}(?:[\s"',}]|$|(?<=[?&][^\s=&?#]*=\*{3})[&#])|bearer\b|basic\b)[^\s"',}]{6,}''',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // Well-known token shapes, wherever they appear.
  (
    RegExp(
      r'\b(?:sk-[A-Za-z0-9_-]{12,}|oc_sk_[A-Za-z0-9_-]{16,}|xai-[A-Za-z0-9_-]{20,}|xox[a-eprs]-[A-Za-z0-9-]{10,}|xapp-[A-Za-z0-9-]{10,}|'
      r'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AIza[0-9A-Za-z_-]{30,}|'
      r'gsk_[A-Za-z0-9]{20,}|hf_[A-Za-z0-9]{20,}|nvapi-[A-Za-z0-9_-]{20,}|'
      r'pplx-[A-Za-z0-9]{20,}|tvly-[A-Za-z0-9-]{12,}|glpat-[A-Za-z0-9_-]{15,}|'
      // Google: newer keys, access tokens and refresh tokens.
      r'AQ\.[A-Za-z0-9_-]{30,}|ya29\.[A-Za-z0-9._-]{20,}|1//0[A-Za-z0-9_-]{20,}|'
      // AWS: a pair as the app takes it, and the keys of Bedrock.
      r'A[KS]IA[0-9A-Z]{16}(?::[A-Za-z0-9/+=]{30,}){0,2}|'
      r'ABSK[A-Za-z0-9+/=_-]{30,}|bedrock-api-key-[A-Za-z0-9+/=_-]{20,}|'
      // Ollama: an id and a secret.
      r'[0-9a-f]{32}\.[A-Za-z0-9_-]{20,}|'
      // A signed token, which a sign-in ends with.
      r'eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*|'
      // Our own: access keys, access and refresh tokens of the gateway.
      r'fc(?:gw|at|rt)_[A-Za-z0-9_-]{20,})',
    ),
    (_) => '[redacted]',
  ),
  // Telegram bot tokens, which sit in the URL path right after "bot".
  (RegExp(r'(?<!\d)\d{8,10}:AA[A-Za-z0-9_-]{30,}'), (_) => '[redacted]'),
];
