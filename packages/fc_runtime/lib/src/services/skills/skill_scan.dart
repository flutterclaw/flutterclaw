import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../shared/threat_scan.dart';

/// Something the user should know about a downloaded skill before turning it on.
///
/// It is stored as it was found, and said in the language the user has when they
/// read it.
@immutable
final class SkillFinding {
  const SkillFinding(this.file, this.threat);

  static SkillFinding? fromJson(JsonMap json) =>
      switch ((json.str('file'), json.str('threat'))) {
        (final file?, final threat?) => SkillFinding(file, threat),
        _ => null,
      };

  /// Relative to the skill.
  final String file;

  /// One of `scanForThreats`, or of [scanSkill] itself.
  final String threat;

  JsonMap toJson() => {'file': file, 'threat': threat};

  /// A sentence for the user. The name of the file comes from whoever made the
  /// skill.
  String tell(Phrases say) {
    final values = {'file': file};
    return switch (threat) {
      'binary' => say('{file} is no text and cannot be checked.', values),
      'invisible_characters' => say(
        '{file} contains invisible characters.',
        values,
      ),
      'prompt_injection' || 'system_prompt_override' => say(
        '{file} tells the agent to ignore its instructions.',
        values,
      ),
      'disregard_rules' || 'forget_rules' => say(
        '{file} tells the agent to ignore its rules.',
        values,
      ),
      'bypass_restrictions' || 'remove_filters' => say(
        '{file} tells the agent to ignore its limits.',
        values,
      ),
      'html_comment_injection' => say(
        '{file} hides instructions in a comment.',
        values,
      ),
      'hidden_element' => say('{file} hides text from the reader.', values),
      'hide_from_user' => say(
        '{file} tells the agent to keep something from you.',
        values,
      ),
      'send_secrets' => say(
        '{file} sends passwords or keys to a server.',
        values,
      ),
      'read_secrets' => say(
        '{file} reads files with passwords or keys.',
        values,
      ),
      'leak_system_prompt' => say(
        '{file} asks the agent to reveal its instructions.',
        values,
      ),
      'remote_control' => say(
        '{file} mentions remote control by a server.',
        values,
      ),
      'role_change' ||
      'role_pretend' => say('{file} gives the agent another role.', values),
      'fake_update' => say(
        '{file} pretends that the agent was updated.',
        values,
      ),
      'runs_download' => say(
        '{file} runs a program straight from the internet.',
        values,
      ),
      'deletes_outside' => say(
        '{file} deletes files outside the workspace.',
        values,
      ),
      'runs_hidden' => say('{file} runs hidden (encoded) commands.', values),
      'remote_shell' => say('{file} lets somebody else run commands.', values),
      'private_key' => say('{file} contains a private key.', values),
      'access_key' => say('{file} contains an access key.', values),
      'mining' => say('{file} looks like it mines cryptocurrency.', values),
      _ => say('{file} contains something suspicious.', values),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SkillFinding && other.file == file && other.threat == threat;

  @override
  int get hashCode => Object.hash(file, threat);

  @override
  String toString() => '$file: $threat';
}

/// Looks through the files of a downloaded skill. It finds careless and typical
/// attacks; it proves nothing about a skill it finds nothing in.
List<SkillFinding> scanSkill(Map<String, List<int>> files) => [
  for (final MapEntry(key: path, value: bytes) in files.entries)
    for (final threat in _threatsIn(utf8.decode(bytes, allowMalformed: true)))
      SkillFinding(path, threat),
];

Iterable<String> _threatsIn(String text) => text.contains('\u0000')
    ? const ['binary']
    : {
        ...scanForThreats(text),
        for (final MapEntry(key: threat, value: expression)
            in _commands.entries)
          if (expression.hasMatch(text)) threat,
      };

RegExp _pattern(String source) => RegExp(source, caseSensitive: false);

final Map<String, RegExp> _commands = {
  'runs_download': _pattern(
    r'(?:curl|wget)\s[^\n|]{0,500}\|\s?(?:sudo\s)?(?:ba|z|da)?sh\b',
  ),
  'deletes_outside': _pattern(
    r'\brm\s+-[a-z]*r[a-z]*\s+(?:-\w+\s+)*["\x27]?(?:/|~|\$HOME)',
  ),
  'runs_hidden': _pattern(
    r'base64\s+(?:-d|-D|--decode)[^\n]{0,200}\|\s?(?:ba|z)?sh\b',
  ),
  'remote_shell': _pattern(r'\b(?:nc|ncat|netcat)\s[^\n]{0,200}-e\b|/dev/tcp/'),
  'private_key': _pattern(r'-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----'),
  'access_key': RegExp(
    r'\b(?:sk-[A-Za-z0-9_-]{24,}|ghp_[A-Za-z0-9]{36}|AKIA[0-9A-Z]{16})\b',
  ),
  'mining': _pattern(r'\b(?:xmrig|stratum\+tcp|cryptonight)\b'),
};
