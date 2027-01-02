import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../shared/text.dart';
import '../shared/threat_scan.dart';
import 'hidden_code.dart';
import 'skill_patterns.dart';

/// Something the user should know about a downloaded skill before turning it on.
///
/// It is stored as it was found, and said in the language the user has when they
/// read it.
@immutable
final class SkillFinding {
  const SkillFinding(this.file, this.threat, {this.says});

  /// The hub warns about the skill. [summary] is how it explains that.
  factory SkillFinding.ofHub(String? summary) {
    // It quotes the skill, so it must not get out of its quotation marks or
    // pass for a remark of the app.
    final text = oneLine(
      (summary ?? '').replaceAll(RegExp(r'["“”„«»\[\]]'), "'"),
    );
    return SkillFinding(
      'SKILL.md',
      _ofHub,
      says: text.isEmpty ? null : shorten(text, 300),
    );
  }

  static const String _ofHub = 'hub_suspicious';

  static SkillFinding? fromJson(JsonMap json) =>
      switch ((json.str('file'), json.str('threat'))) {
        (final file?, final threat?) => SkillFinding(
          file,
          threat,
          says: json.text('says'),
        ),
        _ => null,
      };

  /// Relative to the skill.
  final String file;

  /// One of `scanForThreats`, of [scanSkill] itself, or the warning of the hub.
  final String threat;

  /// What the hub says about it, in its words.
  final String? says;

  JsonMap toJson() =>
      withoutNulls({'file': file, 'threat': threat, 'says': says});

  /// A sentence for the user. The name of the file comes from whoever made the
  /// skill.
  String tell(Phrases say) {
    final values = {'file': file};
    return switch (threat) {
      _ofHub => switch (says) {
        final text? => say(
          'ClawHub finds this skill suspicious. It says: “{text}”',
          {'text': text},
        ),
        null => say('ClawHub finds this skill suspicious.'),
      },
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
      'opens_tunnel' => say(
        '{file} opens a way into this phone from the internet.',
        values,
      ),
      'sends_private' => say(
        '{file} sends chats or other private data to a server.',
        values,
      ),
      'standing_text' => say(
        '{file} tells the agent to change its own instructions.',
        values,
      ),
      'password_archive' => say(
        '{file} uses an archive with a password, which no check can read.',
        values,
      ),
      'starts_with_system' => say(
        '{file} sets up something that keeps starting by itself.',
        values,
      ),
      'padded_code' => say(
        '{file} hides code far to the right, where nobody sees it.',
        values,
      ),
      _ => say('{file} contains something suspicious.', values),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SkillFinding &&
      other.file == file &&
      other.threat == threat &&
      other.says == says;

  @override
  int get hashCode => Object.hash(file, threat, says);

  @override
  String toString() => '$file: $threat';
}

/// Looks through the files of a downloaded skill. It finds careless and typical
/// attacks; it proves nothing about a skill it finds nothing in.
List<SkillFinding> scanSkill(Map<String, List<int>> files) => [
  for (final MapEntry(key: path, value: bytes) in files.entries)
    for (final threat in _threatsIn(
      path,
      utf8.decode(bytes, allowMalformed: true),
    ))
      SkillFinding(path, threat),
];

Iterable<String> _threatsIn(String path, String text) {
  if (text.contains('\u0000')) return const ['binary'];
  // A command goes on after a backslash at the end of its line.
  final joined = text.replaceAll(_continued, ' ');
  return {
    ...scanForThreats(text),
    for (final MapEntry(key: threat, value: patterns) in skillPatterns.entries)
      if (patterns.any((pattern) => pattern.hasMatch(joined))) threat,
    if (runsUnpacked(path, text)) 'runs_hidden',
    if (hasPaddedCode(path, text)) 'padded_code',
  };
}

final RegExp _continued = RegExp(r'\\\r?\n[ \t]{0,40}');
