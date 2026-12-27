import 'package:flutter/foundation.dart';

/// What a [MarkdownBlock] is, as far as its first line tells.
enum MarkdownBlockKind {
  /// Paragraphs, quotes, tables and everything else the parser decides.
  flow,

  /// One item of an outermost list, with everything that is nested in it. Every
  /// item is a block, so that a long list grows without being laid out again.
  item,

  /// Code between fences. Never goes through the parser.
  code,

  /// A formula on its own lines.
  math,
}

/// A piece of Markdown that can be parsed and laid out without its neighbors.
@immutable
final class MarkdownBlock {
  const MarkdownBlock({
    required this.kind,
    required this.source,
    this.language = '',
    this.number,
    this.continuesList = false,
    this.loose = false,
    this.closed = true,
  });

  final MarkdownBlockKind kind;

  /// Lines without the last line break. For code and formulas only the inside.
  final String source;

  /// The word after the opening fence, in lower case.
  final String language;

  /// Of an item of a numbered list. Counted, because `1. 1. 1.` is a valid list.
  final int? number;

  /// An item of the same list as the block before.
  final bool continuesList;

  /// A blank line separates it from the block before. Gives lists more air.
  final bool loose;

  /// Nothing that arrives later can change it.
  final bool closed;

  @override
  bool operator ==(Object other) =>
      other is MarkdownBlock &&
      other.kind == kind &&
      other.source == source &&
      other.language == language &&
      other.number == number &&
      other.continuesList == continuesList &&
      other.loose == loose &&
      other.closed == closed;

  @override
  int get hashCode => Object.hash(kind, source, language, number, closed);

  @override
  String toString() =>
      '${kind.name}${number == null ? '' : ' $number'}${closed ? '' : ' open'}'
      '${language.isEmpty ? '' : ' $language'}: $source';
}
