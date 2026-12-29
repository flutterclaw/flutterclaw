import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import 'tool_error.dart';

/// A result a model reads as compact JSON, without the fields that are null.
ToolResult answer(Map<String, Object?> value, {String? summary}) =>
    ToolResult.json(withoutNulls(value), summary: summary);

/// [text] cut to [max] characters, saying so.
String? cut(String? text, int max) {
  if (text == null || text.length <= max) return text;
  var end = max;
  // Not between the two halves of a character.
  if (text.codeUnitAt(end - 1) & 0xfc00 == 0xd800) end--;
  return '${text.substring(0, end)}… (${text.length - end} more characters)';
}

/// Added to descriptions of tools that a reminder could be mistaken for.
String notifyReminds(Phone phone) =>
    phone.abilities.contains(PhoneAbility.notices)
    ? ' To remind the user of something, use notify with a time.'
    : '';

/// Refuses when [real] is not what the model called it.
///
/// An id means nothing to the user who is asked. The name in the same call
/// does, so it has to be the true one.
void checkMeant(String given, String real) {
  String plain(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  final (name, title) = (plain(given), plain(real));
  // Lists show the beginning of a long one.
  final isPart = name.length >= 150 && title.startsWith(name.substring(0, 150));
  if (name == title || isPart) return;
  throw PhoneToolError(
    'That id belongs to "${cut(real, 200)}". Nothing was done. Take the '
    'id and the name from the same entry of the list.',
    // Others may have written the title, so it must count as theirs.
    wasExecuted: true,
  );
}

/// An empty text is no text.
String? present(String? text) => text == null || text.isEmpty ? null : text;

/// Text of a page or an app inside of a sentence of ours: one line, no double
/// quotes, at most [max] characters.
String oneLineOf(String text, int max) {
  final flat = text
      .replaceAll(RegExp(r'[\s\u2028\u2029]+'), ' ')
      .replaceAll('"', "'")
      .trim();
  if (flat.length <= max) return flat;
  final isInside = flat.codeUnitAt(max - 1) & 0xfc00 == 0xd800;
  return '${flat.substring(0, isInside ? max - 1 : max)}…';
}
