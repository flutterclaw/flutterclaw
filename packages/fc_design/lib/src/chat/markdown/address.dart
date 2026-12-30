import 'package:markdown/markdown.dart' as md;

import 'heal.dart';

/// What is written in the brackets of a link, as an address. A site without
/// `https://` is one too; everything else without a scheme is a file of the
/// agent. Null if it cannot be read.
Uri? addressOf(String written) {
  final text = written.trim();
  final address = Uri.tryParse(text);
  if (address == null || address.hasScheme) return address;
  if (address.hasAuthority) return address.replace(scheme: 'https');
  final site = _site.matchAsPrefix(text)?[1];
  return site != null && _isSite(site)
      ? Uri.tryParse('https://$text')
      : address;
}

/// An address as a person would write it.
String linkLabel(Uri address) {
  final text = address.toString();
  final short = text
      .replaceFirst(RegExp(r'^(?:https://(?:www\.)?|mailto:)'), '')
      .replaceFirst(RegExp(r'/$'), '');
  try {
    final decoded = Uri.decodeFull(short);
    // An encoded character may be there to hide or to turn around others.
    return _hidden.hasMatch(decoded) ? short : decoded;
  } on ArgumentError {
    return short;
  } on FormatException {
    // Older sites write é as `%E9`, which is not UTF-8.
    return short;
  }
}

/// All of [address] with nothing that could look like something else, and cut
/// where it gets longer than anybody reads.
String wholeAddress(Uri address) {
  final text = '$address';
  return text.length <= _longest ? text : '${text.substring(0, _longest)}…';
}

const _longest = 300;

/// Where [address] leads: a site, a mailbox or a number.
String placeOf(Uri address) => switch (address) {
  _ when address.host.isNotEmpty => address.host,
  _ when address.path.isNotEmpty => address.path,
  _ => '$address',
};

/// Whether somebody who reads [text] expects another place than [address].
///
/// Words like "Read more" promise nothing. A site, a mail address or a phone
/// number does.
bool leadsElsewhere(String text, Uri address) {
  // A browser shows the last part, a reader sees the first.
  if (address.isScheme('http') || address.isScheme('https')) {
    if (address.userInfo.isNotEmpty) return true;
    // Letters of other alphabets can look like those of a well-known name.
    if (address.host.contains('%') || address.host.contains('xn--')) {
      return !_sameText(text, address);
    }
  }
  if (_hidden.hasMatch(text.trim())) return true;
  final isMail = address.isScheme('mailto');
  final there = isMail
      ? address.path.split('@').last.toLowerCase()
      : address.host.toLowerCase();
  if (address.isScheme('tel') || address.isScheme('sms')) {
    final shown = text.replaceAll(_notDigit, '');
    final called = address.path.replaceAll(_notDigit, '');
    return shown.length > 5 && !called.endsWith(_withoutZeros(shown));
  }
  if (isMail) {
    for (final match in _mail.allMatches(text)) {
      if (match[0]!.toLowerCase() != address.path.toLowerCase()) return true;
    }
  }
  return _sitesIn(text).any((site) => !_isSameSite(site, there));
}

/// The address itself, as it is written or decoded.
bool _sameText(String text, Uri address) =>
    text.trim() == '$address' || text.trim() == linkLabel(address);

Iterable<String> _sitesIn(String text) sync* {
  for (final match in _site.allMatches(text)) {
    final name = match[1]!.toLowerCase();
    if (match[0] != match[1] || _isSite(name)) yield name;
  }
}

bool _isSameSite(String shown, String real) {
  final (a, b) = (_bare(shown), _bare(real));
  return a == b || a.endsWith('.$b') || b.endsWith('.$a');
}

String _bare(String site) => site.startsWith('www.') ? site.substring(4) : site;

String _withoutZeros(String digits) => digits.replaceFirst(RegExp(r'^0+'), '');

/// Tells `flutter.dev` from `notes.md`, which both have a dot.
bool _isSite(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('www.') || _ends.contains(lower.split('.').last);
}

/// Common last parts of sites that are not also those of files.
const _ends = {
  'com', 'org', 'net', 'edu', 'gov', 'mil', 'int', 'info', 'biz', 'app', //
  'dev', 'io', 'ai', 'co', 'me', 'tv', 'eu', 'uk', 'us', 'ca', 'au', 'nz',
  'ie', 'de', 'at', 'ch', 'fr', 'be', 'nl', 'lu', 'es', 'pt', 'it', 'dk',
  'se', 'no', 'fi', 'is', 'cz', 'sk', 'hu', 'ro', 'bg', 'gr', 'tr', 'ua',
  'ru', 'by', 'kz', 'il', 'ir', 'sa', 'ae', 'eg', 'za', 'ng', 'ke', 'in',
  'pk', 'bd', 'lk', 'cn', 'hk', 'tw', 'jp', 'kr', 'sg', 'my', 'th', 'vn',
  'id', 'br', 'ar', 'cl', 'mx', 'pe', 'uy', 'xyz', 'online', 'site', 'shop',
  'store', 'cloud', 'bank', 'link', 'live', 'news', 'blog', 'page', 'tech',
};

final _site = RegExp(
  r'(?:https?://)?((?:[\p{L}\p{N}_-]+\.)+\p{L}[\p{L}\p{N}-]+)',
  unicode: true,
  caseSensitive: false,
);
final _mail = RegExp(
  r'[\p{L}\p{N}._%+-]+@[\p{L}\p{N}.-]+\.\p{L}{2,}',
  unicode: true,
);
final _notDigit = RegExp('[^0-9]');

/// Characters that are not seen, and those that change the order of others.
final _hidden = RegExp(
  r'[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160'
  r'\u17B4\u17B5\u180B-\u180F\u200B\u200E\u200F\u2028-\u202E\u2060-\u206F'
  r'\u2800\u3164\uFEFF\uFFA0\uFFF0-\uFFFB]',
);

/// Where the picture [element] is. Null while it is still being written, or when
/// nobody can read it.
Uri? pictureAddress(md.Element element) {
  final written = element.attributes['src'] ?? '';
  return written == pendingLink ? null : addressOf(written);
}

/// Where [node] is on the web. Null when it is not a picture from there.
Uri? webPictureAddress(md.Node node) => switch (node) {
  md.Element(tag: 'img') => switch (pictureAddress(node)) {
    final address? when address.isScheme('http') || address.isScheme('https') =>
      address,
    _ => null,
  },
  _ => null,
};
