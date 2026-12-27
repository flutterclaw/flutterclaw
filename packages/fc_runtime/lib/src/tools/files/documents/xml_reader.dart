/// One step through an XML text.
sealed class XmlEvent {
  const XmlEvent();
}

/// The start of an element. [name] has no namespace prefix.
final class XmlOpen extends XmlEvent {
  XmlOpen(this.name, this._attributes, {required this.isEmpty});

  final String name;
  final String _attributes;

  /// Written as `<name/>`. No [XmlClose] follows.
  final bool isEmpty;

  /// Raw values by full name, in order.
  ///
  /// Read on demand: most elements are opened without anybody asking for them.
  late final List<(String, String)> _pairs = _read(_attributes);

  /// The value of the attribute [name], with or without a namespace prefix.
  String? operator [](String name) => _find(
    (full) => full == name || full.endsWith(name) && _hasPrefix(full, name),
  );

  /// The value of the attribute that has the name [name] behind some prefix, for
  /// elements that also have one without.
  String? prefixed(String name) => _find((full) => _hasPrefix(full, name));

  String? _find(bool Function(String full) isWanted) {
    for (final (full, value) in _pairs) {
      if (isWanted(full)) return decodeEntities(value);
    }
    return null;
  }

  static bool _hasPrefix(String full, String name) =>
      full.length > name.length &&
      full.codeUnitAt(full.length - name.length - 1) == 0x3a &&
      full.endsWith(name);

  static List<(String, String)> _read(String source) {
    final pairs = <(String, String)>[];
    var at = 0;
    while (true) {
      final equals = source.indexOf('=', at);
      if (equals < 0) return pairs;
      var open = equals + 1;
      while (open < source.length && source.codeUnitAt(open) <= 0x20) {
        open++;
      }
      if (open >= source.length) return pairs;
      final quote = source[open];
      final close = source.indexOf(quote, open + 1);
      if (quote != '"' && quote != "'" || close < 0) return pairs;
      pairs.add((
        source.substring(at, equals).trim(),
        source.substring(open + 1, close),
      ));
      at = close + 1;
    }
  }
}

final class XmlClose extends XmlEvent {
  const XmlClose(this.name);

  final String name;
}

final class XmlText extends XmlEvent {
  const XmlText(this.text);

  final String text;
}

/// Goes through [source] from start to end without building a tree, which for a
/// large sheet would take many times the memory of its text.
///
/// Forgiving on purpose, because the source may have been cut off. Entities a
/// document declares itself are not expanded, so a small one cannot grow.
Iterable<XmlEvent> readXml(String source) => _Events(source);

final class _Events extends Iterable<XmlEvent> {
  _Events(this._source);

  final String _source;

  @override
  Iterator<XmlEvent> get iterator => _Reader(_source);
}

final class _Reader implements Iterator<XmlEvent> {
  _Reader(this._source);

  final String _source;
  int _at = 0;

  @override
  late XmlEvent current;

  @override
  bool moveNext() {
    while (_at < _source.length) {
      if (_source.codeUnitAt(_at) != 0x3c) {
        final tag = _source.indexOf('<', _at);
        final end = tag < 0 ? _source.length : tag;
        current = XmlText(decodeEntities(_source.substring(_at, end)));
        _at = end;
        return true;
      }
      if (_source.startsWith('<!--', _at)) {
        _at = _after(_source, '-->', _at + 4);
      } else if (_source.startsWith('<![CDATA[', _at)) {
        final end = _source.indexOf(']]>', _at + 9);
        current = XmlText(
          _source.substring(_at + 9, end < 0 ? _source.length : end),
        );
        _at = end < 0 ? _source.length : end + 3;
        return true;
      } else if (_source.startsWith('<?', _at)) {
        _at = _after(_source, '?>', _at + 2);
      } else if (_source.startsWith('<!', _at)) {
        _at = _afterDeclaration(_source, _at + 2);
      } else {
        final end = _endOfTag(_source, _at + 1);
        if (end < 0) return false;
        current = _tag(_source.substring(_at + 1, end));
        _at = end + 1;
        return true;
      }
    }
    return false;
  }
}

XmlEvent _tag(String inside) {
  if (inside.startsWith('/')) return XmlClose(_local(inside.substring(1)));
  final isEmpty = inside.endsWith('/');
  final body = isEmpty ? inside.substring(0, inside.length - 1) : inside;
  var end = 0;
  while (end < body.length && body.codeUnitAt(end) > 0x20) {
    end++;
  }
  return XmlOpen(
    _local(body.substring(0, end)),
    body.substring(end),
    isEmpty: isEmpty,
  );
}

String _local(String name) {
  final trimmed = name.trim();
  return trimmed.substring(trimmed.indexOf(':') + 1);
}

/// The `>` that ends a tag, which can also stand inside an attribute.
int _endOfTag(String source, int from) {
  var quote = 0;
  for (var i = from; i < source.length; i++) {
    final char = source.codeUnitAt(i);
    if (quote != 0) {
      if (char == quote) quote = 0;
    } else if (char == 0x22 || char == 0x27) {
      quote = char;
    } else if (char == 0x3e) {
      return i;
    }
  }
  return -1;
}

int _after(String source, String end, int from) {
  final at = source.indexOf(end, from);
  return at < 0 ? source.length : at + end.length;
}

/// A document type can hold declarations in brackets.
int _afterDeclaration(String source, int from) {
  var depth = 0;
  for (var i = from; i < source.length; i++) {
    switch (source[i]) {
      case '[':
        depth++;
      case ']':
        depth--;
      case '>' when depth <= 0:
        return i + 1;
    }
  }
  return source.length;
}

final RegExp _entity = RegExp(
  r'&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});',
);

String decodeEntities(String text) => !text.contains('&')
    ? text
    : text.replaceAllMapped(_entity, (match) {
        final body = match[1]!;
        final code = body.startsWith('#x')
            ? int.parse(body.substring(2), radix: 16)
            : body.startsWith('#')
            ? int.parse(body.substring(1))
            : _named[body];
        final isCharacter =
            code != null &&
            code > 0 &&
            code <= 0x10ffff &&
            (code < 0xd800 || code > 0xdfff);
        return isCharacter ? String.fromCharCode(code) : match[0]!;
      });

/// Those of XML, and the ones that books use most.
const Map<String, int> _named = {
  'lt': 0x3c,
  'gt': 0x3e,
  'amp': 0x26,
  'quot': 0x22,
  'apos': 0x27,
  'nbsp': 0xa0,
  'copy': 0xa9,
  'laquo': 0xab,
  'raquo': 0xbb,
  'ndash': 0x2013,
  'mdash': 0x2014,
  'lsquo': 0x2018,
  'rsquo': 0x2019,
  'ldquo': 0x201c,
  'rdquo': 0x201d,
  'bull': 0x2022,
  'hellip': 0x2026,
};
