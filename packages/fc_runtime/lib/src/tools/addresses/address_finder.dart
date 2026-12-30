import 'dart:convert';

/// Calls [found] with every web address written in [text], as somebody would
/// open it: with its scheme, and without the signs that belong to the sentence
/// around it. Where that is a matter of taste, each reading is one.
///
/// Sites without a scheme count unless [onlyWithScheme] is set, also in a mail
/// address. With [about], only what has that in it is looked at, which makes it
/// much quicker for long text.
void findAddresses(
  String text,
  void Function(Uri address) found, {
  bool onlyWithScheme = false,
  String about = '',
}) {
  final source = _unescaped(text);
  if (about.isEmpty) {
    return _scan(source, 0, source.length, found, onlyWithScheme);
  }
  var done = 0;
  for (final match in RegExp(
    RegExp.escape(about),
    caseSensitive: false,
  ).allMatches(source)) {
    final at = match.start;
    if (at < done) continue;
    var from = at;
    while (from > 0 && !_ends(source.codeUnitAt(from - 1))) {
      from--;
    }
    var to = at;
    while (to < source.length && !_ends(source.codeUnitAt(to))) {
      to++;
    }
    _scan(source, from, to, found, onlyWithScheme);
    done = to;
  }
}

/// The addresses with a scheme that are a part of [url], as they are or in codes.
/// Some sites send a request on to the address they find in it.
Set<Uri> addressesInside(Uri url) {
  final found = <Uri>{};
  var text = '$url'.split('://').skip(1).join('://');
  for (var i = 0; i < 3; i++) {
    findAddresses(text, onlyWithScheme: true, found.add);
    if (!text.contains('%')) break;
    try {
      text = withoutCodes(text);
    } on ArgumentError {
      // Not a code but a percent sign.
      break;
    }
  }
  return found;
}

/// [text] of an address with the letters that its codes stand for, and a blank for
/// each `+`. Older sites write é as `%E9`, which is not UTF-8. Throws an
/// [ArgumentError] when a percent sign begins no code.
String withoutCodes(String text) {
  try {
    return Uri.decodeQueryComponent(text);
  } on FormatException {
    return Uri.decodeQueryComponent(text, encoding: latin1);
  }
}

/// Takes one step for each character and builds nothing where no address is.
void _scan(
  String source,
  int from,
  int length,
  void Function(Uri address) found,
  bool onlyWithScheme,
) {
  // Where the text begins that no address was found in yet.
  var free = from;
  var i = from;
  while (i < length) {
    final unit = source.codeUnitAt(i);
    if (unit == _colon &&
        i + 3 < length &&
        source.codeUnitAt(i + 1) == _slash &&
        source.codeUnitAt(i + 2) == _slash) {
      var start = i;
      while (start > free && _isOfScheme(source.codeUnitAt(start - 1))) {
        start--;
      }
      final end = _endOf(source, i + 3);
      if (start < i) _tell(source.substring(start, end), found);
      free = i = end;
      continue;
    }
    if (unit == _dot &&
        !onlyWithScheme &&
        i > free &&
        i + 1 < length &&
        _isOfHost(source.codeUnitAt(i - 1)) &&
        _isOfHost(source.codeUnitAt(i + 1))) {
      var start = i;
      while (start > free && _isOfHost(source.codeUnitAt(start - 1))) {
        start--;
      }
      var end = i;
      var lastDot = i;
      while (end < length &&
          (_isOfHost(source.codeUnitAt(end)) ||
              source.codeUnitAt(end) == _dot &&
                  end + 1 < length &&
                  _isOfHost(source.codeUnitAt(end + 1)))) {
        if (source.codeUnitAt(end) == _dot) lastDot = end;
        end++;
      }
      // `3.14` and `1.2.3` are no sites, and `a.b` is hardly one.
      final isSite =
          end - lastDot > 2 && !_isDigit(source.codeUnitAt(lastDot + 1));
      if (isSite) {
        final hasMore =
            end < length &&
            const {_slash, _colon, _question}.contains(source.codeUnitAt(end));
        if (hasMore) end = _endOf(source, end);
        _tell('https://${source.substring(start, end)}', found);
      }
      free = i = end;
      continue;
    }
    i++;
  }
}

/// JSON writes slashes and `&` in ways of its own.
String _unescaped(String text) => _escaped.hasMatch(text)
    ? text.replaceAll(r'\/', '/').replaceAll(r'\u0026', '&')
    : text;

// Searching with a pattern is several times quicker than with a string.
final RegExp _escaped = RegExp(r':\\/\\/|\\u0026');

int _endOf(String text, int from) {
  var end = from;
  while (end < text.length && !_ends(text.codeUnitAt(end))) {
    // The end of a link in Markdown whose words are an address.
    if (text.codeUnitAt(end) == _closing &&
        end + 1 < text.length &&
        text.codeUnitAt(end + 1) == _opening) {
      break;
    }
    end++;
  }
  return end;
}

void _tell(String written, void Function(Uri address) found) {
  // Longer than any server accepts.
  if (written.length > _maxLength) return;
  var text = written;
  for (final mark in _marks) {
    final at = text.indexOf(mark);
    if (at > 0) text = text.substring(0, at);
  }
  _tellOne(text, found);
  if (text.contains('&amp;')) {
    text = text.replaceAll('&amp;', '&');
    _tellOne(text, found);
  }
  for (var i = 0; i < _maxClosing && text.isNotEmpty; i++) {
    if (!_closingSigns.contains(text[text.length - 1])) break;
    text = text.substring(0, text.length - 1);
    _tellOne(text, found);
  }
}

void _tellOne(String text, void Function(Uri address) found) {
  final url = Uri.tryParse(text);
  if (url != null && url.host.isNotEmpty) found(url);
}

/// How HTML writes the signs that end an address.
const List<String> _marks = ['&quot;', '&lt;', '&gt;', '&#39;', '&#34;'];

const String _closingSigns = '.,;:!?)]*_~…';
const int _maxClosing = 6;
const int _maxLength = 8000;

const int _colon = 0x3a;
const int _slash = 0x2f;
const int _dot = 0x2e;
const int _question = 0x3f;
const int _closing = 0x5d;
const int _opening = 0x28;

bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

bool _isLetter(int unit) =>
    unit >= 0x61 && unit <= 0x7a || unit >= 0x41 && unit <= 0x5a;

bool _isOfScheme(int unit) =>
    _isLetter(unit) || _isDigit(unit) || unit == 0x2b || unit == 0x2d;

/// Letters of other scripts are part of a name, their signs are not.
bool _isOfHost(int unit) =>
    _isLetter(unit) ||
    _isDigit(unit) ||
    unit == 0x2d ||
    unit == 0x5f ||
    unit >= 0xa1 && !_isForeignSign(unit);

/// Quotes, spaces, dashes and full stops outside of ASCII.
bool _isForeignSign(int unit) =>
    unit <= 0xbf ||
    unit >= 0x2000 && unit <= 0x206f ||
    unit >= 0x3000 && unit <= 0x303f ||
    unit >= 0xff00 && unit <= 0xff0f ||
    unit >= 0xff1a && unit <= 0xff20;

/// Space, quotes, brackets that no address has, and controls.
bool _ends(int unit) => switch (unit) {
  <= 0x20 || 0x22 || 0x27 || 0x3c || 0x3e || 0x5c || 0x5e || 0x60 => true,
  0x7b || 0x7c || 0x7d || 0x7f => true,
  _ => unit >= 0x80 && _isForeignSign(unit),
};
