/// Removes credentials from text that is about to be logged, shown in a
/// diagnostic or returned to a model.
///
/// This is a safety net, not a licence to log secrets: code that knows a value
/// is secret must not pass it to a logger in the first place.
String redactSecrets(String text) => _apply(_rules, text);

/// Like [redactSecrets], for what an agent reads and works with: the output of a
/// command, a page, a summary. A link has to stay whole to lead somewhere, and a
/// line that only names a secret, such as `key = os.environ['KEY']`, holds none.
/// An agent that gets it with a hole saves the file of the user with the hole.
///
/// The price: a password that looks like such a line stays, for example
/// `correct.horse.battery`, `MyPass(1)word` or `letmein (default)`.
///
/// Never for a log, an error, an export or the question whether a text has a
/// secret in it.
String redactForReading(String text) => _apply(_rulesForReading, text);

/// Like [redactSecrets], for a log or an export that somebody passes on. It also
/// hides what stands behind a name in capitals, such as `TODOIST_TOKEN=`.
///
/// Not for the question whether a text has a secret in it: there a setting such as
/// `SORT_KEY=created_at2` would be refused.
String redactForSharing(String text) => _apply(_rulesForSharing, text);

/// Hides only keys that are known by their shape. They have no sign in them that
/// means something to a shell, so that somebody who judges a command still sees
/// all of it that does something.
String redactKeys(String text) => _apply(_keys, text);

String _apply(List<(RegExp, String Function(Match))> rules, String text) {
  var out = text;
  for (final (pattern, replace) in rules) {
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
  _parameter(
    'token|ticket|key|api_key|apikey|access_token|refresh_token|'
    'client_secret|secret|password|signature|sig|code',
  ),
  ..._everywhere,
  _named(''),
  ..._shapes,
  // Whoever has the address of a webhook can write there.
  (
    RegExp(
      r'(\bdiscord(?:app)?\.com/api/(?:v\d+/)?webhooks/\d+/)[\w-]{30,}',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  (
    RegExp(
      r'(\bhooks\.slack\.com/(?:services|workflows|triggers)/)[\w/-]{20,}',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
];

final List<(RegExp, String Function(Match))> _rulesForSharing = [
  ..._rules,
  // Only a value with letters and digits and without a slash, which is no path,
  // no number and no name of a column.
  (
    RegExp(
      r'''(\b(?:(?:[A-Z][A-Z0-9_]*_)?(?:TOKEN|SECRET|PASS|PASSWORD)|[A-Z][A-Z0-9_]*_KEY)["']?\s*=\s*["']?)'''
      r'''(?![$<{%]|[^\s\\"',}]*/)(?=[^\s\\"',}]*[0-9])(?=[^\s\\"',}]*[A-Za-z])[^\s\\"',}]{6,}''',
    ),
    _keepPrefix,
  ),
];

final List<(RegExp, String Function(Match))> _rulesForReading = [
  // No link to a file or an invitation needs one of these.
  _parameter(
    'api_key|apikey|refresh_token|client_secret|password',
    r'(?![$<{])',
  ),
  ..._everywhere,
  _named(_noSecret),
  ..._shapes,
];

(RegExp, String Function(Match)) _parameter(
  String names, [
  String exceptions = '',
]) => (
  RegExp(
    '([?&](?:$names)=)$exceptions'
    r'(?!\*{3}(?:[&\s"#]|$))[^&\s"#]+',
    caseSensitive: false,
  ),
  _keepPrefix,
);

/// A value behind the name of a secret, unless [exceptions] match it.
(RegExp, String Function(Match)) _named(String exceptions) => (
  // Only in an address do & and # end the value, and so the stars.
  RegExp(
    r'''(["']?(?:authorization|x-api-key|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|password|bot[_-]?token)["']?\s*[:=]\s*["']?)(?!\[redacted\]|\*{3}(?:[\s"',}]|$|(?<=[?&][^\s=&?#]*=\*{3})[&#])|bearer\b|basic\b)'''
    '$exceptions'
    r'''[^\s"',}]{6,}''',
    caseSensitive: false,
  ),
  _keepPrefix,
);

/// What only names a secret or the place where it is, and prose.
const String _noSecret =
    '(?!'
    // $NAME, ${NAME}, $(command), <token>, {token} and %NAME%.
    r'\$[\w{(]|[<{]|%[\w(]'
    // os.environ['KEY'], input('Password: ') and config.password.
    r'|[a-z_.]+\s?[(\[]|(?:[a-z_]+\.)+[a-z_]+(?![\w.-])'
    // A word with more words behind it, a type, or the name once more.
    r'|[a-z]+ [a-z]|(?:none|null|string|secretstr|required|optional|undefined)\b'
    r'|\w*(?:api_?key|token|secret|password)(?![\w.-])'
    ')';

final List<(RegExp, String Function(Match))> _everywhere = [
  // user:password@host
  (RegExp(r'(://[^/\s:@]+:)(?!\*{3}@)[^@\s/]+(?=@)'), _keepPrefix),
  // The value of a header, whatever it looks like, unless it only names the
  // place of the secret, as `$TOKEN` and `<token>` do.
  (
    RegExp(
      r'''(\bauthorization[\\"']*\s*[:=]\s*[\\"']*(?:bearer|basic)\s+)(?![$<{\[%])[^\s\\"',}]{6,}''',
      caseSensitive: false,
    ),
    _keepPrefix,
  ),
  // Without the name of the header only what no word looks like: "basic" and
  // "bearer" are also ordinary words.
  (
    RegExp(
      r'(\b(?:[Bb]earer|BEARER|[Bb]asic|BASIC)\s+)'
      r'(?=[A-Za-z._~+/-]*[0-9=]|(?:[A-Za-z]*[a-z][A-Z]){2})'
      r'[A-Za-z0-9._~+/=-]{8,}',
    ),
    _keepPrefix,
  ),
];

final List<(RegExp, String Function(Match))> _shapes = [
  ..._keys,
  // A whole private key. The longest have some 10,000 characters, and a search
  // without an end fails in a text of several megabytes.
  (
    RegExp(
      r'(-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----)'
      r'((?:[^-]|-(?!----)){40,20000})(?=-----END )',
    ),
    // A program that only puts the two lines around a key has none.
    (m) => _keyLine.hasMatch(m[2]!) ? _keepPrefix(m) : m[0]!,
  ),
];

final RegExp _keyLine = RegExp('[A-Za-z0-9+/]{40}');

final List<(RegExp, String Function(Match))> _keys = [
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
      // Payments, mail, packages, notes, tables, servers, voices and shops.
      r'(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9+/=]{24,}|'
      r'SG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{32,}|key-[0-9a-f]{32}\b|'
      r'npm_[A-Za-z0-9]{36}|pypi-[A-Za-z0-9_-]{50,}|'
      r'(?:secret|ntn)_[A-Za-z0-9]{40,}|lin_api_[A-Za-z0-9]{32,}|'
      r'pat[A-Za-z0-9]{14}\.[0-9a-f]{64}|do[opr]_v1_[0-9a-f]{64}|'
      r'sbp_[0-9a-f]{40}|vcp_[A-Za-z0-9]{40,}|shp(?:at|ca|pa|ss)_[0-9a-fA-F]{32}|'
      r'r8_[A-Za-z0-9]{37}|sk_[0-9a-f]{40,}|fc-[0-9a-f]{32}\b|csk-[a-z0-9]{40,}|'
      // A bot of Discord: its number, the time and a signature.
      r'(?:M[DTjz]|N[DTjz]|O[DT])[A-Za-z0-9]{22,26}\.[A-Za-z0-9_-]{6}\.[A-Za-z0-9_-]{27,}|'
      // Our own: access keys, access and refresh tokens of the gateway.
      r'fc(?:gw|at|rt)_[A-Za-z0-9_-]{20,})',
    ),
    (_) => '[redacted]',
  ),
  // Telegram bot tokens, which sit in the URL path right after "bot".
  (RegExp(r'(?<!\d)\d{8,10}:AA[A-Za-z0-9_-]{30,}'), (_) => '[redacted]'),
];
