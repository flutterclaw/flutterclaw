import 'dart:convert';

import 'package:crypto/crypto.dart';

/// SHA-256 of the documents version 1 put into every new workspace: a guide for
/// the agent, a list of tools and placeholders. Nobody wrote them, and what they
/// say is not true of version 2.
const Set<String> _templates = {
  // 1.0.0 to 1.0.9. Nothing changed them later, so many phones still have them.
  ..._unknownIn200,
  '79d99d67955a5e754db641d1d814692c7bd6d3d0d5f23f9ba7d2ba7aa9dc8625',
  'eab93aee43f7290061b0b1f64a6188cc882d11988ef3def85c7657d941c93c3a',
};

/// Those that 2.0.0 took for something the user had written.
const Set<String> _unknownIn200 = {
  '146cec3705c3ec419b7aca1adb8adc4c897ea985b483aa09786576b7044e7f96',
  '9fde8114a1d00a58beb42ab3f56abbd24433409dc9d9ba65163ca434a28da840',
};

const String _nothingYet =
    r'\*\((?:Not yet defined|Define your preferences)[^\n]*\)\*';

final RegExp _placeholder = RegExp(
  r'^# (?:Identity|Soul|User|Memory|Periodic Tasks)\s*'
  '(?:$_nothingYet|- Check connectivity status)?\$',
);

/// [text] without the line that version 1 put where nobody had written anything
/// yet. It often stayed there when somebody did, below it.
String withoutPlaceholder(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll(RegExp('^$_nothingYet[ \t]*\n*', multiLine: true), '');

/// The personality of an agent for which no style was chosen.
final RegExp _usualSoul = RegExp(
  r'^# Soul\n\nI am [^\n]*, a helpful and friendly personal AI assistant\.\n'
  r'I value: helpfulness, honesty, and being proactive\.\n'
  r'My tone is helpful and friendly\.\nI use [^\n]* as my signature\.$',
);

/// Whether [text] is as version 1 made it.
bool isUntouchedTemplate(String text) {
  final plain = _plain(text);
  return plain.isEmpty ||
      _placeholder.hasMatch(plain) ||
      _usualSoul.hasMatch(plain) ||
      _templates.contains(_digestOf(plain));
}

/// Whether [text] is as version 1 made it, and 2.0.0 did not know that.
bool isTemplateUnknownIn200(String text) =>
    _unknownIn200.contains(_digestOf(_plain(text)));

String _plain(String text) => text.replaceAll('\r\n', '\n').trim();

String _digestOf(String text) => sha256.convert(utf8.encode(text)).toString();

/// Name and emoji from `IDENTITY.md`, which had the last word in version 1,
/// and the rest of it. An agent or its user wrote the file, so a field can look
/// like `Name: Luna`, `**Name**: Luna` or `- **Name:** Luna`.
({String? name, String? emoji, String rest}) readIdentity(String text) {
  if (isUntouchedTemplate(text)) return (name: null, emoji: null, rest: '');
  final lines = withoutPlaceholder(text).split('\n');
  // What nobody has read stays in the rest, for the agent.
  final read = <int>{};
  String? field(String name) {
    final pattern = RegExp('^[\\W_]*$name[\\W_]*:(.*)', caseSensitive: false);
    for (final (index, line) in lines.indexed) {
      if (pattern.firstMatch(line)?[1] case final after?) {
        read.add(index);
        if (_valueOf(after) case final value?) return value;
      }
    }
    final value = _anywhere(name, text);
    return value == null || _isField.hasMatch(value) ? null : value;
  }

  final (name, emoji) = (field('Name'), field('Emoji'));
  final rest = [
    for (final (index, line) in lines.indexed)
      if (!read.contains(index) && !_byVersion1.hasMatch(line))
        line.trimRight(),
  ].join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return (name: name, emoji: emoji, rest: rest);
}

/// The name and the emoji that 2.0.0 found in `IDENTITY.md`. The agents it made
/// got their ids from there.
({String? name, String? emoji}) identityIn200(String text) =>
    isUntouchedTemplate(text)
    ? (name: null, emoji: null)
    : (name: _anywhere('Name', text), emoji: _anywhere('Emoji', text));

/// What stands behind the word [name], as version 1 looked for it.
String? _anywhere(String name, String text) => _valueOf(
  RegExp('(?:$name|${name.toLowerCase()})[:\\s]+(.+)').firstMatch(text)?[1],
);

String? _valueOf(String? text) {
  final value = text?.replaceAll(RegExp('[*_`]'), '').trim() ?? '';
  return value.isEmpty ? null : value;
}

final RegExp _isField = RegExp(r'^\W*\w[^:]*:');

/// Lines that version 1 wrote by itself, and that say nothing about the agent.
final RegExp _byVersion1 = RegExp(
  r'^\W*(?:Identity\W*$|Model\W*:'
  r'|Type\W*:\W*Personal AI Assistant\W*$'
  r'|Vibe\W*:\W*helpful and friendly\W*$)',
  caseSensitive: false,
);

/// Whether the first conversation was still going on, by the text of
/// `BOOTSTRAP.md`. An agent emptied it at the end. Only the greeting of an agent
/// that was made in the app did not ask for that and stayed for ever.
bool isUnfinished(String? bootstrap) =>
    bootstrap != null &&
    bootstrap.trim().isNotEmpty &&
    !bootstrap.contains('Welcome! This is your first interaction with');

/// What somebody wrote into a document of version 1. Null when it is as version 1
/// made it.
String? ownText(String? text) => text == null || isUntouchedTemplate(text)
    ? null
    : withoutPlaceholder(text).trim();

/// The standing instructions, of the texts in `AGENTS.md` and `TOOLS.md`.
String? guideOf({required String? guide, required String? tools}) {
  final own = ownText(guide);
  final ownTools = ownText(tools);
  return ownTools == null ? own : [?own, toolsSection(ownTools)].join('\n\n');
}

/// What was in `TOOLS.md`, as a part of the standing instructions.
String toolsSection(String text) => '## Tools\n\n${withoutTitle(text)}';

/// [text] without the title that only repeats what the document is.
String withoutTitle(String text) =>
    text.trim().replaceFirst(RegExp(r'^#[ \t]+[^\n]*(?:\n+|$)'), '').trim();
