/// One step through an XML text.
sealed class XmlEvent {
  const XmlEvent();
}

/// The start of an element. [name] has no namespace prefix.
final class XmlOpen extends XmlEvent {
  const XmlOpen(this.name, this._attributes, {required this.isEmpty});

  final String name;
  final String _attributes;

  /// Written as `<name/>`. No [XmlClose] follows.
  final bool isEmpty;

  /// The value of the attribute [name], without its namespace prefix.
  ///
  /// Read on demand: most elements of a sheet are opened without anybody asking
  /// for them.
  String? operator [](String name) {
    for (final match in _attribute.allMatches(_attributes)) {
      final full = match[1]!;
      if (full == name || full.endsWith(':$name')) {
        return decodeEntities(match[2] ?? match[3] ?? '');
      }
    }
    return null;
  }

  static final RegExp _attribute = RegExp(
    r'''([^\s=/"'<>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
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
Iterable<XmlEvent> readXml(String source) sync* {
  var at = 0;
  while (at < source.length) {
    final tag = source.indexOf('<', at);
    if (tag < 0) {
      yield XmlText(decodeEntities(source.substring(at)));
      return;
    }
    if (tag > at) yield XmlText(decodeEntities(source.substring(at, tag)));
    if (source.startsWith('<!--', tag)) {
      at = _after(source, '-->', tag + 4);
    } else if (source.startsWith('<![CDATA[', tag)) {
      final end = source.indexOf(']]>', tag + 9);
      yield XmlText(source.substring(tag + 9, end < 0 ? source.length : end));
      at = end < 0 ? source.length : end + 3;
    } else if (source.startsWith('<?', tag)) {
      at = _after(source, '?>', tag + 2);
    } else if (source.startsWith('<!', tag)) {
      at = _afterDeclaration(source, tag + 2);
    } else {
      final end = _endOfTag(source, tag + 1);
      if (end < 0) return;
      yield _tag(source.substring(tag + 1, end));
      at = end + 1;
    }
  }
}

/// The text of [source] without its tags.
String textOfXml(String source) => [
  for (final event in readXml(source))
    if (event is XmlText) event.text,
].join();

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
  String? quote;
  for (var i = from; i < source.length; i++) {
    final char = source[i];
    if (quote != null) {
      if (char == quote) quote = null;
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '>') {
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

final RegExp _entity = RegExp(r'&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-z]{2,4});');

String decodeEntities(String text) => !text.contains('&')
    ? text
    : text.replaceAllMapped(_entity, (match) {
        final body = match[1]!;
        final code = body.startsWith('#x')
            ? int.parse(body.substring(2), radix: 16)
            : body.startsWith('#')
            ? int.parse(body.substring(1))
            : const {
                'lt': 0x3c,
                'gt': 0x3e,
                'amp': 0x26,
                'quot': 0x22,
                'apos': 0x27,
              }[body];
        final isCharacter =
            code != null &&
            code > 0 &&
            code <= 0x10ffff &&
            (code < 0xd800 || code > 0xdfff);
        return isCharacter ? String.fromCharCode(code) : match[0]!;
      });
