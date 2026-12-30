import 'routine_recipients.dart' show joinedLetter;

/// Whether [task] has the email [address] in it, as a whole and in any case:
/// neither `juana.ana@example.com` nor `ana@example.com.evil.test` names
/// `ana@example.com`.
///
/// Nearly every sign may stand in an address. Those that people put around one
/// or before it, such as quotation marks and bullets, count as that only where
/// they are used like that, and so does the `=` behind the name of a field, as in
/// `to=ana@example.com`. In doubt the address is not named.
bool namesMailAddress(String address, String task) =>
    address.isNotEmpty &&
    RegExp(RegExp.escape(address), caseSensitive: false)
        .allMatches(task)
        .any(
          (match) => _isWhole(
            task.substring(0, match.start),
            task.substring(match.end),
          ),
        );

bool _isWhole(String before, String after) {
  final goesOn =
      _domainGoesOn.hasMatch(after) &&
      // Some languages write the next word without a space.
      !joinedLetter.hasMatch(_first(after));
  if (goesOn) return false;
  final isCell = before.endsWith('|') && after.startsWith('|');
  if (isCell || _beginsAfter(before)) return true;
  final marks = _marks.firstMatch(before)?[0];
  return marks != null &&
      after.startsWith(marks) &&
      _beginsAfter(before.substring(0, before.length - marks.length));
}

bool _beginsAfter(String before) {
  if (before.isEmpty) return true;
  final last = String.fromCharCode(before.runes.last);
  return !_partOfName.hasMatch(last) ||
      joinedLetter.hasMatch(last) ||
      _bullet.hasMatch(before) ||
      _field.hasMatch(before) ||
      _otherAddress.hasMatch(before);
}

String _first(String text) =>
    text.isEmpty ? '' : String.fromCharCode(text.runes.first);

/// Letters of all alphabets, digits and the signs of RFC 5322, 3.2.3.
final RegExp _partOfName = RegExp(
  r"[\p{L}\p{M}\p{N}!#$%&'*+/=?^_`{|}~.\-]",
  unicode: true,
);

final RegExp _domainGoesOn = RegExp(
  r'^(?:[\p{L}\p{M}\p{N}@]|[-_.]+[\p{L}\p{M}\p{N}@])',
  unicode: true,
);

/// What stands on both sides of a word that is quoted or stressed.
final RegExp _marks = RegExp(r"(?:'|`+|\*+|_+)$");

/// A sign at the beginning of a line of a list.
final RegExp _bullet = RegExp(r'(?:^|\n)[ \t]*[-*+]$');

/// How agents write down a call of a tool, also in the tasks they make.
final RegExp _field = RegExp(
  r'(?<![\p{L}\p{M}\p{N}.%+_-])(?:to|b?cc|e?mail|address|recipients?)=$',
  unicode: true,
  caseSensitive: false,
);

/// Another address and a sign between the two.
final RegExp _otherAddress = RegExp(r'@[\p{L}\p{N}.\-]+[/|&]$', unicode: true);
