/// [host] as it goes over the network: `münchen.de` is `xn--mnchen-3ya.de`.
///
/// `Uri` keeps letters outside of ASCII as percent codes, which no name server
/// knows and nobody can read. A name that cannot be written like this stays as
/// it is.
String asciiHost(String host) {
  if (!host.contains('%') && !host.contains(_notAscii)) return host;
  final String name;
  try {
    // It does not take letters that are written out.
    final letters = host.contains('%') ? Uri.decodeComponent(host) : host;
    name = letters.toLowerCase();
  } on ArgumentError {
    return host;
  } on FormatException {
    // Its codes are not UTF-8.
    return host;
  }
  return [
    for (final label in name.split(_dots))
      label.contains(_notAscii) ? 'xn--${_encode(label)}' : label,
  ].join('.');
}

/// The letters behind a name such as `xn--mnchen-3ya.de`. Null when [host] has
/// no such part, or when it cannot be read.
String? readableHost(String host) {
  if (!host.contains('xn--')) return null;
  final labels = <String>[];
  for (final label in host.split('.')) {
    if (!label.startsWith('xn--')) {
      labels.add(label);
      continue;
    }
    final letters = _decode(label.substring(4));
    if (letters == null) return null;
    labels.add(letters);
  }
  return labels.join('.');
}

final RegExp _notAscii = RegExp('[^\u0000-\u007f]');

/// The full stops of other scripts separate the parts of a name as well.
final RegExp _dots = RegExp('[.\u3002\uff0e\uff61]');

// Punycode, RFC 3492. The names are those of the document.
const int _base = 36;
const int _tMin = 1;
const int _tMax = 26;
const int _skew = 38;
const int _damp = 700;
const int _initialBias = 72;
const int _initialN = 128;
const int _maxRune = 0x10ffff;

/// Longer parts of a name do not exist.
const int _maxLabel = 63;

int _adapt(int delta, int length, {required bool isFirst}) {
  var rest = isFirst ? delta ~/ _damp : delta ~/ 2;
  rest += rest ~/ length;
  var k = 0;
  while (rest > ((_base - _tMin) * _tMax) ~/ 2) {
    rest ~/= _base - _tMin;
    k += _base;
  }
  return k + (_base - _tMin + 1) * rest ~/ (rest + _skew);
}

int _threshold(int k, int bias) => (k - bias).clamp(_tMin, _tMax);

String _encode(String label) {
  final runes = label.runes.toList();
  final out = StringBuffer()
    ..writeAll([
      for (final rune in runes)
        if (rune < _initialN) String.fromCharCode(rune),
    ]);
  final plain = out.length;
  if (plain > 0) out.write('-');
  var n = _initialN;
  var delta = 0;
  var bias = _initialBias;
  var handled = plain;
  while (handled < runes.length) {
    final next = runes
        .where((rune) => rune >= n)
        .reduce((a, b) => a < b ? a : b);
    delta += (next - n) * (handled + 1);
    n = next;
    for (final rune in runes) {
      if (rune < n) delta++;
      if (rune != n) continue;
      var q = delta;
      for (var k = _base; ; k += _base) {
        final t = _threshold(k, bias);
        if (q < t) break;
        out.write(_digit(t + (q - t) % (_base - t)));
        q = (q - t) ~/ (_base - t);
      }
      out.write(_digit(q));
      bias = _adapt(delta, handled + 1, isFirst: handled == plain);
      delta = 0;
      handled++;
    }
    delta++;
    n++;
  }
  return out.toString();
}

String _digit(int value) =>
    String.fromCharCode(value < 26 ? 0x61 + value : 0x30 + value - 26);

String? _decode(String text) {
  if (text.length > _maxLabel) return null;
  final split = text.lastIndexOf('-');
  final runes = split > 0 ? text.substring(0, split).runes.toList() : <int>[];
  var n = _initialN;
  var i = 0;
  var bias = _initialBias;
  var at = split + 1;
  while (at < text.length) {
    final before = i;
    var weight = 1;
    for (var k = _base; ; k += _base) {
      if (at >= text.length) return null;
      final unit = text.codeUnitAt(at++);
      final digit = switch (unit) {
        >= 0x61 && <= 0x7a => unit - 0x61,
        >= 0x30 && <= 0x39 => unit - 0x30 + 26,
        _ => null,
      };
      if (digit == null) return null;
      i += digit * weight;
      if (i > _maxRune * (_maxLabel + 1)) return null;
      final t = _threshold(k, bias);
      if (digit < t) break;
      weight *= _base - t;
    }
    final length = runes.length + 1;
    bias = _adapt(i - before, length, isFirst: before == 0);
    n += i ~/ length;
    i %= length;
    if (n > _maxRune || (n >= 0xd800 && n < 0xe000)) return null;
    runes.insert(i++, n);
  }
  return String.fromCharCodes(runes);
}
