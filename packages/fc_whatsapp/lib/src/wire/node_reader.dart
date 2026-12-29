import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'address.dart';
import 'node.dart';
import 'node_tags.dart';
import 'token_table.dart';

/// How many bytes a stanza may have when it is unpacked.
const maxNodeBytes = 8 * 1024 * 1024;

/// How deep the children of a stanza may lie in each other.
const maxNodeDepth = 32;

/// How many elements a stanza may have. The largest real ones list the members
/// of all groups.
const maxNodes = 250000;

/// Reads the binary form of a stanza, which is the content of one frame. Whatever
/// is not valid, or larger than the limits, ends in a [FormatException].
WaNode decodeNode(Uint8List frame) {
  if (frame.isEmpty) throw const FormatException('Stanza: empty');
  final body = Uint8List.sublistView(frame, 1);
  final isCompressed = frame[0] & 2 != 0;
  if (!isCompressed && body.length > maxNodeBytes) {
    throw const FormatException('Stanza: too large');
  }
  return _NodeReader(isCompressed ? _inflate(body) : body).node(1);
}

/// Stops as soon as the result is too large, before it takes up the memory.
Uint8List _inflate(Uint8List body) {
  final out = BytesBuilder(copy: false);
  final filter = RawZLibFilter.inflateFilter()..process(body, 0, body.length);
  var part = filter.processed();
  while (part != null) {
    if (out.length + part.length > maxNodeBytes) {
      throw const FormatException('Stanza: too large');
    }
    out.add(part);
    part = filter.processed();
  }
  return out.takeBytes();
}

final class _NodeReader {
  _NodeReader(this._bytes);

  final Uint8List _bytes;
  int _at = 0;
  int _nodes = 0;

  WaNode node(int depth) {
    if (depth > maxNodeDepth || ++_nodes > maxNodes) {
      throw const FormatException('Stanza: too many parts');
    }
    final length = _listLength(_byte());
    if (length == 0) throw const FormatException('Stanza: no element');
    final tag = _text(_byte());
    if (tag.isEmpty) throw const FormatException('Stanza: no tag');
    final attributes = <String, String>{};
    for (var i = (length - 1) ~/ 2; i > 0; i--) {
      final name = _text(_byte());
      attributes[name] = _text(_byte());
    }
    if (length.isOdd) return WaNode(tag, attributes: attributes);

    final kind = _byte();
    switch (kind) {
      case NodeTag.empty || NodeTag.list8 || NodeTag.list16:
        final count = _listLength(kind);
        final children = <WaNode>[];
        for (var i = 0; i < count; i++) {
          children.add(node(depth + 1));
        }
        return WaNode(tag, attributes: attributes, children: children);
      case NodeTag.bytes8 || NodeTag.bytes20 || NodeTag.bytes32:
        final bytes = Uint8List.fromList(_slice(_bytesLength(kind)));
        return WaNode.bytes(tag, bytes, attributes: attributes);
      default:
        return WaNode.text(tag, _text(kind), attributes: attributes);
    }
  }

  int _byte() {
    if (_at >= _bytes.length) throw const FormatException('Stanza: cut off');
    return _bytes[_at++];
  }

  int _number(int length) {
    var value = 0;
    for (var i = 0; i < length; i++) {
      value = value << 8 | _byte();
    }
    return value;
  }

  Uint8List _slice(int length) {
    if (length > _bytes.length - _at) {
      throw const FormatException('Stanza: cut off');
    }
    return Uint8List.sublistView(_bytes, _at, _at += length);
  }

  int _listLength(int tag) => switch (tag) {
    NodeTag.empty => 0,
    NodeTag.list8 => _byte(),
    NodeTag.list16 => _number(2),
    _ => throw const FormatException('Stanza: no list'),
  };

  int _bytesLength(int tag) => switch (tag) {
    NodeTag.bytes8 => _byte(),
    NodeTag.bytes20 => _number(3) & 0xfffff,
    _ => _number(4),
  };

  String _text(int tag) {
    if (tag > 0 && tag <= singleTokens.length) return singleTokens[tag - 1];
    switch (tag) {
      case NodeTag.empty:
        return '';
      case >= NodeTag.dictionary && < NodeTag.dictionary + 4:
        return doubleTokens[tag - NodeTag.dictionary][_byte()];
      case NodeTag.bytes8 || NodeTag.bytes20 || NodeTag.bytes32:
        return utf8.decode(_slice(_bytesLength(tag)), allowMalformed: true);
      case NodeTag.hex:
        return _packed(hexLetters);
      case NodeTag.digits:
        return _packed(digitLetters);
      case NodeTag.address:
        final user = _part();
        final server = _part();
        if (server.isEmpty) throw const FormatException('Stanza: no server');
        return '$user@$server';
      case NodeTag.deviceAddress:
        final domain = _byte();
        final device = _byte();
        return PackedAddress.unpack(domain, device, _part());
      case NodeTag.facebookAddress:
        final user = _part();
        final device = _number(2);
        return '$user:$device@${_part()}';
      case NodeTag.interopAddress:
        final user = _part();
        final device = _number(2);
        final integrator = _number(2);
        return '$integrator-$user:$device@${_part()}';
      default:
        throw const FormatException('Stanza: no text');
    }
  }

  /// A part of an address. An address in an address would be a way to let this
  /// call itself without an end.
  String _part() {
    final tag = _byte();
    if (tag >= NodeTag.interopAddress && tag <= NodeTag.deviceAddress ||
        tag == NodeTag.address) {
      throw const FormatException('Stanza: an address in an address');
    }
    return _text(tag);
  }

  String _packed(String letters) {
    final head = _byte();
    final bytes = _slice(head & 0x7f);
    final isOdd = head & 0x80 != 0;
    if (isOdd && bytes.isEmpty) throw const FormatException('Stanza: cut off');
    final out = StringBuffer();
    for (var i = 0; i < 2 * bytes.length - (isOdd ? 1 : 0); i++) {
      final value = i.isEven ? bytes[i ~/ 2] >> 4 : bytes[i ~/ 2] & 15;
      if (value >= letters.length) {
        throw const FormatException('Stanza: no letter');
      }
      out.write(letters[value]);
    }
    return out.toString();
  }
}
