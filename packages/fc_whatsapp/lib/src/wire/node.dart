import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'address.dart';

/// One element of the stanzas of WhatsApp. It is like one of XML: a tag, attributes,
/// and then either children, a text, bytes or nothing.
@immutable
final class WaNode {
  const WaNode(this.tag, {this.attributes = const {}, List<WaNode>? children})
    : content = children;

  const WaNode.text(
    this.tag,
    String this.content, {
    this.attributes = const {},
  });

  const WaNode.bytes(
    this.tag,
    Uint8List this.content, {
    this.attributes = const {},
  });

  final String tag;
  final Map<String, String> attributes;

  /// A `List<WaNode>`, a [String], a [Uint8List] or null.
  final Object? content;

  /// The value of an attribute.
  String? operator [](String attribute) => attributes[attribute];

  /// The value of an attribute as a number, or null when it is none.
  int? number(String attribute) => switch (attributes[attribute]) {
    final value? => int.tryParse(value),
    null => null,
  };

  /// The value of an attribute as an address, or null when it is none.
  WaAddress? address(String attribute) =>
      WaAddress.tryParse(attributes[attribute]);

  List<WaNode> get children => switch (content) {
    final List<WaNode> children => children,
    _ => const [],
  };

  /// The first child with [tag].
  WaNode? child(String tag) {
    for (final child in children) {
      if (child.tag == tag) return child;
    }
    return null;
  }

  Iterable<WaNode> childrenNamed(String tag) =>
      children.where((child) => child.tag == tag);

  /// The content as bytes. A short one can arrive as a text, because the codec
  /// has a shorter form for digits and for known words.
  Uint8List? get bytes => switch (content) {
    final Uint8List bytes => bytes,
    final String text => utf8.encode(text),
    _ => null,
  };

  String? get text => switch (content) {
    final Uint8List bytes => utf8.decode(bytes, allowMalformed: true),
    final String text => text,
    _ => null,
  };

  /// Only what may stand in a log: neither values nor the content.
  @override
  String toString() {
    final what = switch (content) {
      final List<WaNode> children => children.map((child) => child.tag),
      final Uint8List bytes => '${bytes.length} bytes',
      null => 'empty',
      _ => 'text',
    };
    return 'WaNode($tag, ${attributes.keys}, $what)';
  }
}
