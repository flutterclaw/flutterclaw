import 'dart:convert';

import 'package:crypto/crypto.dart';

/// SHA-256 of the documents version 1 put into every new workspace: a guide for
/// the agent, a list of tools and placeholders. Nobody wrote them, and what they
/// say is not true of version 2.
const Set<String> _templates = {
  '79d99d67955a5e754db641d1d814692c7bd6d3d0d5f23f9ba7d2ba7aa9dc8625',
  'eab93aee43f7290061b0b1f64a6188cc882d11988ef3def85c7657d941c93c3a',
};

final RegExp _placeholder = RegExp(
  r'^# (?:Identity|Soul|User|Memory|Periodic Tasks)\s*'
  r'(?:\*\((?:Not yet defined|Define your preferences)[^\n]*\)\*'
  r'|- Check connectivity status)?$',
);

/// The personality of an agent for which no style was chosen.
final RegExp _usualSoul = RegExp(
  r'^# Soul\n\nI am [^\n]*, a helpful and friendly personal AI assistant\.\n'
  r'I value: helpfulness, honesty, and being proactive\.\n'
  r'My tone is helpful and friendly\.\nI use [^\n]* as my signature\.$',
);

/// Whether [text] is as version 1 made it.
bool isUntouchedTemplate(String text) {
  final plain = text.replaceAll('\r\n', '\n').trim();
  return plain.isEmpty ||
      _placeholder.hasMatch(plain) ||
      _usualSoul.hasMatch(plain) ||
      _templates.contains(sha256.convert(utf8.encode(plain)).toString());
}

/// Name and emoji from `IDENTITY.md`, which had the last word in version 1,
/// and the rest of it.
({String? name, String? emoji, String rest}) readIdentity(String text) {
  if (isUntouchedTemplate(text)) return (name: null, emoji: null, rest: '');
  String? field(String name) {
    final value = RegExp('(?:$name|${name.toLowerCase()})[:\\s]+(.+)')
        .firstMatch(text)?[1]
        ?.replaceAll(RegExp('[*_`]'), '')
        .trim();
    return value == null || value.isEmpty ? null : value;
  }

  final rest = [
    for (final line in text.split('\n'))
      if (!_ownFields.hasMatch(line)) line.trimRight(),
  ].join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return (name: field('Name'), emoji: field('Emoji'), rest: rest);
}

/// Lines version 2 keeps elsewhere, or that version 1 wrote by itself.
final RegExp _ownFields = RegExp(
  r'^\W*(?:Identity\W*$|(?:Name|Emoji|Model)\W*:'
  r'|Type\W*:\W*Personal AI Assistant\W*$'
  r'|Vibe\W*:\W*helpful and friendly\W*$)',
  caseSensitive: false,
);

/// [text] without the title that only repeats what the document is.
String withoutTitle(String text) =>
    text.trim().replaceFirst(RegExp(r'^#[ \t]+[^\n]*(?:\n+|$)'), '').trim();
