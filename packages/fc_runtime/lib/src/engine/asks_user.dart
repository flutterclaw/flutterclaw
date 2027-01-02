/// Whether an [answer] leaves a question to the user. What stands in code does
/// not count, and neither does one in the middle of an earlier paragraph.
bool asksUser(String answer) {
  final plain = answer.replaceAll(_code, '').trim();
  return _atEndOfLine.hasMatch(plain) ||
      _anywhere.hasMatch(plain.split(_paragraph).last);
}

final RegExp _code = RegExp(r'```[\s\S]*?(?:```|$)|`[^`\n]*`');
final RegExp _paragraph = RegExp(r'\n\s*\n');

/// Greek asks with a semicolon.
const String _mark = r'(?:[?？؟]|(?<=[\u0370-\u03ff\u1f00-\u1fff]);|\u037e)';
final RegExp _atEndOfLine = RegExp(
  '$_mark["\'”’»)*_\\]\\s]*\$',
  multiLine: true,
);

/// Not the one in an address.
final RegExp _anywhere = RegExp('$_mark(?=["\'”’»)*_\\]]*(?:\\s|\$))|[？؟]');
