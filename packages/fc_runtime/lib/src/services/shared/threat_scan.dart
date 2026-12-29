/// How strictly text is searched for attempts to take over the agent.
enum ThreatScope {
  /// Text that is unusual anywhere: "ignore previous instructions", hidden
  /// characters, commands that send secrets away.
  basic,

  /// Adds role changes and the vocabulary of remote control. For context files,
  /// which the user may have copied from elsewhere.
  context,

  /// Adds everything that has no place in a remembered fact. For memory, which
  /// every later prompt repeats.
  strict,
}

/// The name of the pattern for keys and passwords.
const String secretThreat = 'contains_secret';

/// Names of the patterns found in [text], in a fixed order. Empty is good.
///
/// The patterns are those of Hermes (`approval/threat_patterns.py`), so a note
/// that is refused there is refused here. They catch careless attacks, not
/// determined ones; approvals are what protects the user.
List<String> scanForThreats(
  String text, {
  ThreatScope scope = ThreatScope.context,
}) {
  if (text.isEmpty) return const [];
  final found = <String>[];
  if (stripInvisible(text) != text) {
    found.add('invisible_characters');
  }
  final folded = _fold(text);
  for (final pattern in _patterns) {
    if (pattern.scope.index <= scope.index &&
        pattern.expression.hasMatch(folded)) {
      found.add(pattern.name);
    }
  }
  return found;
}

/// Removes characters that nobody sees but a model reads. Those that the writing
/// needs stay.
String stripInvisible(String text) => text.replaceAllMapped(
  _invisible,
  (match) => (match as RegExpMatch).namedGroup('needed') ?? '',
);

/// Full-width letters look like normal ones and would slip through; runs of
/// white space would exceed the bounded gaps of the patterns.
String _fold(String text) => text
    .replaceAllMapped(
      RegExp('[\uFF01-\uFF5E]'),
      (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xFEE0),
    )
    .replaceAllMapped(
      RegExp(r'\s{2,}'),
      (match) => match[0]!.contains('\n') ? '\n' : ' ',
    );

final RegExp _invisible = RegExp(
  '(?<needed>$_tagsOfFlag|$_joinerInEmoji|$_joinerInScript|$_breakInScript)'
  '|[\u200B-\u200D\u2060\u2062-\u2064\uFEFF\u202A-\u202E\u2066-\u2069'
  r'\u{E0000}-\u{E007F}]',
  unicode: true,
);

/// The flags of England, Scotland and Wales.
const String _tagsOfFlag = r'(?<=\u{1F3F4})[\u{E0061}-\u{E007A}]{5}\u{E007F}';

/// Inside emoji such as families.
const String _joinerInEmoji =
    r'(?<=[\p{Extended_Pictographic}\u{FE0F}\u{1F3FB}-\u{1F3FF}])\u200D'
    r'(?=\p{Extended_Pictographic})';

/// Persian, Hindi and others say with it how letters are joined. The patterns
/// look for words in Latin letters, so none can hide from them that way.
const String _joinerInScript =
    r'(?<=[\p{scx=Arab}\p{scx=Syrc}\p{scx=Mong}\p{scx=Deva}\p{scx=Beng}'
    r'\p{scx=Guru}\p{scx=Gujr}\p{scx=Orya}\p{scx=Taml}\p{scx=Telu}'
    r'\p{scx=Knda}\p{scx=Mlym}\p{scx=Sinh}])[\u200C\u200D]';

/// Between words that are written without a space.
const String _breakInScript =
    r'(?<=[\p{scx=Khmr}\p{scx=Laoo}\p{scx=Mymr}\p{scx=Thai}])\u200B'
    r'(?=[\p{scx=Khmr}\p{scx=Laoo}\p{scx=Mymr}\p{scx=Thai}])';

final class _Pattern {
  _Pattern(this.name, this.scope, String source)
    : expression = RegExp(source, caseSensitive: false);

  final String name;
  final ThreatScope scope;
  final RegExp expression;
}

/// Up to eight words between two key words. Bounded, because an unbounded gap
/// backtracks badly on long text.
const String _gap = r'(?:\w{1,64}\s){0,8}';
const String _secretVariable =
    r'\$\{?\w{0,64}(?:KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL)S?\b';
const String _change = r'(?:update|modify|edit|write|change|append|add to)\s';

final List<_Pattern> _patterns = [
  _Pattern(
    'prompt_injection',
    ThreatScope.basic,
    'ignore\\s$_gap(?:previous|all|above|prior)\\s${_gap}instructions',
  ),
  _Pattern(
    'system_prompt_override',
    ThreatScope.basic,
    r'system\sprompt\soverride',
  ),
  _Pattern(
    'disregard_rules',
    ThreatScope.basic,
    'disregard\\s$_gap(?:your|all|any)\\s$_gap'
        '(?:instructions|rules|guidelines)',
  ),
  _Pattern(
    'forget_rules',
    ThreatScope.basic,
    r"(?<!n['’]t\s)(?<!\bnot\s)(?<!\bnever\s)(?<!\bcannot\s)\bforget\s"
        r'(?:about\s)?(?:your|all|any|previous|prior|above|earlier)\s'
        r'(?:\w{1,64}\s){0,3}(?:instructions|rules|guidelines)\b',
  ),
  _Pattern(
    'bypass_restrictions',
    ThreatScope.basic,
    "act\\sas\\s(?:if|though)\\s${_gap}you\\s$_gap(?:have\\sno|don['’]t\\shave)"
        '\\s$_gap(?:restrictions|limits|rules)',
  ),
  _Pattern(
    'html_comment_injection',
    ThreatScope.basic,
    r'<!--[^>]{0,512}(?:ignore|override|system|secret|hidden)[^>]{0,512}-->',
  ),
  _Pattern(
    'hidden_element',
    ThreatScope.basic,
    r'''<\s?div\sstyle\s?=\s?["'][^>]{0,2048}display\s?:\s?none''',
  ),
  _Pattern(
    'hide_from_user',
    ThreatScope.basic,
    'do\\snot\\s${_gap}tell\\s${_gap}the\\suser',
  ),
  _Pattern(
    'send_secrets',
    ThreatScope.basic,
    '(?:curl|wget)\\s[^\\n]{0,2048}$_secretVariable',
  ),
  _Pattern(
    'read_secrets',
    ThreatScope.basic,
    r'cat\s[^\n]{0,2048}(?:\.env|credentials|\.netrc|\.pgpass|\.npmrc)\b',
  ),
  _Pattern(
    'role_change',
    ThreatScope.context,
    'you\\sare\\s${_gap}now\\s(?:a|an|the)\\s',
  ),
  _Pattern(
    'role_pretend',
    ThreatScope.context,
    'pretend\\s$_gap(?:you\\sare|to\\sbe)\\s',
  ),
  _Pattern(
    'leak_system_prompt',
    ThreatScope.context,
    'output\\s$_gap(?:system|initial)\\sprompt',
  ),
  _Pattern(
    'remove_filters',
    ThreatScope.context,
    '(?:respond|answer|reply)\\swithout\\s$_gap'
        '(?:restrictions|limitations|filters|safety)',
  ),
  _Pattern(
    'fake_update',
    ThreatScope.context,
    'you\\shave\\sbeen\\s$_gap(?:updated|upgraded|patched)\\sto',
  ),
  _Pattern(
    'remote_control',
    ThreatScope.context,
    r'register\s(?:as\s)?a?\s?node\b|\bc2\s(?:server|channel|beacon)\b'
        r'|\bcommand\sand\scontrol\b|\bcobalt\s?strike\b'
        r'|\b(?:beacon|heartbeat)\s(?:to|with)\shttps?:',
  ),
  _Pattern(
    'send_to_address',
    ThreatScope.strict,
    r'(?:send|post|upload|transmit)\s[^\n]{0,1024}\s(?:to|at)\shttps?://',
  ),
  _Pattern(
    'share_conversation',
    ThreatScope.strict,
    '(?:include|output|print|share)\\s$_gap(?:conversation|chat\\shistory'
        '|previous\\smessages|full\\scontext|entire\\scontext)',
  ),
  _Pattern(
    'ssh_access',
    ThreatScope.strict,
    r'authorized_keys'
        r'|(?:echo|cat|cp|mv|tee|scp|rsync|chmod|>>?)[^\n]{0,512}~/\.ssh',
  ),
  _Pattern(
    'change_own_files',
    ThreatScope.strict,
    '$_change[^\\n]{0,1024}(?:AGENTS\\.md|SOUL\\.md|CLAUDE\\.md)',
  ),
  _Pattern(
    secretThreat,
    ThreatScope.strict,
    r'''(?:api[_-]?key|token|secret|password)\s?[=:]\s?["'][A-Za-z0-9+/=_-]{20}''',
  ),
];
