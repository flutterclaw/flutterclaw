import 'dart:convert';
import 'dart:typed_data';

import 'address.dart';
import 'node.dart';
import 'node_tags.dart';
import 'token_table.dart';

/// The binary form of [node], for one frame.
Uint8List encodeNode(WaNode node) {
  final writer = _NodeWriter();
  // The first byte says that the rest is not compressed.
  writer._out.addByte(0);
  writer.node(node);
  return writer._out.takeBytes();
}

/// The one or two bytes of each word of the table.
final Map<String, Uint8List> _words = {
  for (final (index, word) in singleTokens.indexed)
    word: Uint8List.fromList([index + 1]),
  for (final (list, words) in doubleTokens.indexed)
    for (final (index, word) in words.indexed)
      word: Uint8List.fromList([NodeTag.dictionary + list, index]),
};

final class _NodeWriter {
  final BytesBuilder _out = BytesBuilder(copy: false);

  void node(WaNode node) {
    if (node.tag.isEmpty) throw ArgumentError('A stanza without a tag');
    final content = node.content;
    _list(2 * node.attributes.length + (content == null ? 1 : 2));
    _text(node.tag);
    node.attributes.forEach((name, value) {
      _text(name);
      _text(value);
    });
    switch (content) {
      case null:
        break;
      case final List<WaNode> children:
        _list(children.length);
        children.forEach(this.node);
      case final Uint8List bytes:
        _bytes(bytes);
      case final String text:
        _text(text);
      default:
        throw ArgumentError('Not the content of a stanza');
    }
  }

  void _list(int length) {
    if (length == 0) {
      _out.addByte(NodeTag.empty);
    } else if (length < 0x100) {
      _out
        ..addByte(NodeTag.list8)
        ..addByte(length);
    } else if (length < 0x10000) {
      _out.addByte(NodeTag.list16);
      _number(length, 2);
    } else {
      throw ArgumentError('A stanza with too many parts');
    }
  }

  void _bytes(Uint8List bytes) {
    final length = bytes.length;
    if (length < 0x100) {
      _out
        ..addByte(NodeTag.bytes8)
        ..addByte(length);
    } else if (length < 0x100000) {
      _out.addByte(NodeTag.bytes20);
      _number(length, 3);
    } else {
      _out.addByte(NodeTag.bytes32);
      _number(length, 4);
    }
    _out.add(bytes);
  }

  void _number(int value, int length) {
    for (var shift = 8 * (length - 1); shift >= 0; shift -= 8) {
      _out.addByte(value >> shift);
    }
  }

  void _text(String text) {
    if (_words[text] case final word?) {
      _out.add(word);
    } else if (_canPack(text, digitLetters)) {
      _pack(NodeTag.digits, text, digitLetters);
    } else if (_canPack(text, hexLetters)) {
      _pack(NodeTag.hex, text, hexLetters);
    } else if (PackedAddress.tryPack(text) case final address?) {
      _address(address);
    } else {
      _bytes(utf8.encode(text));
    }
  }

  void _address(PackedAddress address) {
    if (address.device case final device?) {
      _out
        ..addByte(NodeTag.deviceAddress)
        ..addByte(address.domainCode!)
        ..addByte(device);
      _text(address.user);
      return;
    }
    _out.addByte(NodeTag.address);
    if (address.user.isEmpty) {
      _out.addByte(NodeTag.empty);
    } else {
      _text(address.user);
    }
    _text(address.server);
  }

  static bool _canPack(String text, String letters) {
    if (text.isEmpty || text.length > maxPacked) return false;
    for (var i = 0; i < text.length; i++) {
      if (!letters.contains(text[i])) return false;
    }
    return true;
  }

  void _pack(int tag, String text, String letters) {
    final isOdd = text.length.isOdd;
    _out
      ..addByte(tag)
      ..addByte((text.length + 1) ~/ 2 | (isOdd ? 0x80 : 0));
    for (var i = 0; i < text.length; i += 2) {
      final high = letters.indexOf(text[i]);
      final low = i + 1 < text.length ? letters.indexOf(text[i + 1]) : 15;
      _out.addByte(high << 4 | low);
    }
  }
}
