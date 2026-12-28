import '../net/host_kind.dart';
import 'shell_syntax.dart';

/// A word of a command that may have a host in it, and how sure that is.
typedef HostWord = (String written, HostPlace place);

/// The host in a word such as `http://me@nas:80/x`, `[::1]:80` or `nas`, and how
/// it is shown. A part that is only known when the command runs counts as a
/// number, as in `192.168.1.$i`. Null when none of it is known.
({String name, String shown})? hostIn(String word) {
  final host = _hostIn(word.replaceAll(_gap, unknownText));
  return host == null || host.replaceAll(unknownText, '').isEmpty
      ? null
      : (
          name: host.replaceAll(unknownText, '1'),
          shown: host.replaceAll(unknownText, '…'),
        );
}

String? _hostIn(String word) {
  // Only programs for the web forgive a third slash. `file:///x` has no host.
  if (_withoutHost.hasMatch(word)) return null;
  var rest = word.trim().replaceFirst(_scheme, '');
  // `{1..254}` of the shell and `[1-254]` of curl.
  rest = rest.replaceAllMapped(_series, (match) => match[1] ?? match[2]!);
  final end = rest.indexOf(RegExp(r'[/?#\\]'));
  if (end >= 0) rest = rest.substring(0, end);
  rest = rest.substring(rest.lastIndexOf('@') + 1);
  if (rest.contains('%') && !rest.contains(':')) {
    try {
      rest = Uri.decodeComponent(rest);
    } on ArgumentError {
      return null;
    }
  }
  if (rest.startsWith('[')) {
    final close = rest.indexOf(']');
    return close < 0 ? null : rest.substring(1, close);
  }
  final colon = rest.indexOf(':');
  // An IPv6 address has more than one.
  if (colon >= 0 && rest.indexOf(':', colon + 1) < 0) {
    rest = rest.substring(0, colon);
  }
  return rest.isEmpty ? null : rest;
}

/// What stands behind the scheme is not always the name of a machine:
/// `s3://photos` is not.
HostPlace placeOf(String address) => !address.contains('://')
    ? HostPlace.unsure
    : _usualScheme.hasMatch(address)
    ? HostPlace.certain
    : HostPlace.likely;

/// Every part of [text] that is a host for sure.
Iterable<HostWord> hostsWithin(String text) sync* {
  for (final match in _part.allMatches(text)) {
    yield (match[0]!, HostPlace.likely);
  }
}

/// The addresses in a script of another language, and its texts that are one.
/// What it puts together itself is only known when it runs.
Iterable<HostWord> hostsInCode(String text) sync* {
  for (final match in _addressInCode.allMatches(text)) {
    yield (match[0]!, placeOf(match[0]!));
  }
  for (final match in _textInCode.allMatches(text)) {
    yield (match[1]!, HostPlace.unsure);
  }
}

final RegExp _scheme = RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:/|/(?=/))/*');
final RegExp _withoutHost = RegExp(
  r'^\s*(?!https?:|ftps?:)[a-zA-Z][a-zA-Z0-9+.-]*:(?:///|/(?!/))|^\s*file:',
  caseSensitive: false,
);
final RegExp _usualScheme = RegExp(
  r'^\s*(?:git\+)?(?:https?|wss?|s?ftps?|ssh|git|rtsps?|mqtts?|smb|vnc|rdp|redis'
  r'|postgres(?:ql)?|mysql|mariadb|mongodb|amqps?|tcp|udp)://',
  caseSensitive: false,
);

/// `{}` of `xargs`, and what other languages put into a text later.
final RegExp _gap = RegExp(r'\{\w*\}|%[ds](?![0-9a-fA-F])');
final RegExp _series = RegExp(
  r'\{(\w+)\.\.\w+(?:\.\.\w+)?\}|\[(\w+)-\w+(?::\d+)?\]',
);
final RegExp _part = RegExp(r'\[[0-9a-fA-F:.]+\]|[^\s,;=@:/\[\]]+');
final RegExp _addressInCode = RegExp(
  r'''[a-zA-Z][a-zA-Z0-9+.-]*://[^\s'"`<>\\)]+''',
);
final RegExp _textInCode = RegExp(r'''['"`]([^'"`\s]{3,260})(?=['"`])''');
