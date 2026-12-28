import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/direction.dart';
import 'parser.dart';

export '../../foundation/direction.dart';

/// The direction of [nodes] by their first letter. Commands and the names of files
/// are in Latin letters in every language: they decide only if there is nothing
/// else.
TextDirection directionOfNodes(List<md.Node> nodes, TextDirection around) {
  final words = StringBuffer();
  final code = StringBuffer();
  void read(List<md.Node> nodes) {
    for (final node in nodes) {
      switch (node) {
        case md.Element(tag: 'code'):
          code.write(node.textContent);
        case md.Element(tag: MarkdownTag.math):
          break;
        case md.Element(:final children):
          read(children ?? const []);
        default:
          words.write(node.textContent);
      }
    }
  }

  read(nodes);
  return textDirectionOf('$words', textDirectionOf('$code', around));
}
