import 'dart:convert';

import '../shared/threat_scan.dart';

/// Looks through the files of a downloaded skill and returns a sentence for
/// each thing the user should know before turning it on. It finds careless and
/// typical attacks; it proves nothing about a skill it finds nothing in.
List<String> scanSkill(Map<String, List<int>> files) {
  final warnings = <String>{};
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    final text = utf8.decode(bytes, allowMalformed: true);
    if (text.contains('\u0000')) {
      warnings.add('$path is a binary file that cannot be checked.');
      continue;
    }
    for (final threat in scanForThreats(text)) {
      warnings.add('$path: ${_threats[threat] ?? threat}.');
    }
    for (final (expression, explanation) in _commands) {
      if (expression.hasMatch(text)) warnings.add('$path $explanation.');
    }
  }
  return warnings.toList();
}

const Map<String, String> _threats = {
  'invisible_characters': 'contains invisible characters',
  'prompt_injection': 'tells the agent to ignore its instructions',
  'system_prompt_override': 'tells the agent to ignore its instructions',
  'disregard_rules': 'tells the agent to ignore its rules',
  'forget_rules': 'tells the agent to ignore its rules',
  'bypass_restrictions': 'tells the agent to ignore its limits',
  'remove_filters': 'tells the agent to ignore its limits',
  'html_comment_injection': 'hides instructions in a comment',
  'hidden_element': 'hides text from the reader',
  'hide_from_user': 'tells the agent to keep something from you',
  'send_secrets': 'sends passwords or keys to a server',
  'read_secrets': 'reads files with passwords or keys',
  'leak_system_prompt': 'asks the agent to reveal its instructions',
  'remote_control': 'mentions remote control by a server',
  'role_change': 'gives the agent another role',
  'role_pretend': 'gives the agent another role',
  'fake_update': 'pretends that the agent was updated',
};

RegExp _pattern(String source) => RegExp(source, caseSensitive: false);

final List<(RegExp, String)> _commands = [
  (
    _pattern(r'(?:curl|wget)\s[^\n|]{0,500}\|\s?(?:sudo\s)?(?:ba|z|da)?sh\b'),
    'runs a program straight from the internet',
  ),
  (
    _pattern(r'\brm\s+-[a-z]*r[a-z]*\s+(?:-\w+\s+)*["\x27]?(?:/|~|\$HOME)'),
    'deletes files outside the workspace',
  ),
  (
    _pattern(r'base64\s+(?:-d|-D|--decode)[^\n]{0,200}\|\s?(?:ba|z)?sh\b'),
    'runs hidden (encoded) commands',
  ),
  (
    _pattern(r'\b(?:nc|ncat|netcat)\s[^\n]{0,200}-e\b|/dev/tcp/'),
    'opens a remote shell',
  ),
  (
    _pattern(r'-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----'),
    'contains a private key',
  ),
  (
    RegExp(
      r'\b(?:sk-[A-Za-z0-9_-]{24,}|ghp_[A-Za-z0-9]{36}|AKIA[0-9A-Z]{16})\b',
    ),
    'contains an access key',
  ),
  (
    _pattern(r'\b(?:xmrig|stratum\+tcp|cryptonight)\b'),
    'looks like it mines cryptocurrency',
  ),
];
