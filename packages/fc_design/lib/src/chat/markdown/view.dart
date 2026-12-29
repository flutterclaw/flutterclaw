import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../output/code_block.dart';
import '../output/table.dart';
import 'address.dart';
import 'blocks.dart';
import 'direction.dart';
import 'image.dart';
import 'list_item.dart';
import 'math.dart';
import 'parser.dart';
import 'quote.dart';
import 'scope.dart';
import 'text.dart';
import 'web_pictures.dart';

/// Shows one block. Built once for a block that is closed.
class MarkdownBlockView extends StatelessWidget {
  const MarkdownBlockView({required this.parsed, this.before, super.key});

  final ParsedBlock parsed;

  /// The block above, which decides about the space between the two.
  final ParsedBlock? before;

  @override
  Widget build(BuildContext context) {
    final block = parsed.block;
    final style = MarkdownScope.of(context).style;
    final content = switch (block.kind) {
      MarkdownBlockKind.code => FcCodeBlock(
        code: block.source,
        language: block.language,
      ),
      MarkdownBlockKind.math => Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
        child: Center(
          child: MarkdownFormula(
            block.source,
            display: true,
            open: !block.closed,
            style: style,
          ),
        ),
      ),
      MarkdownBlockKind.item => _TopItem(parsed: parsed, style: style),
      MarkdownBlockKind.flow => MarkdownNodes(parsed.nodes, style: style),
    };
    return Padding(
      padding: EdgeInsets.only(top: _spaceAbove(before, parsed)),
      child: content,
    );
  }

  static double _spaceAbove(ParsedBlock? before, ParsedBlock block) {
    if (before == null) return 0;
    if (block.block.continuesList) {
      return block.block.loose ? FcSpace.x2 : FcSpace.x1;
    }
    if (_isHeading(before)) return FcSpace.x2;
    if (_isHeading(block)) return FcSpace.x5;
    return FcSpace.x3;
  }

  static bool _isHeading(ParsedBlock parsed) =>
      parsed.nodes.firstOrNull is md.Element &&
      _headings.contains((parsed.nodes.first as md.Element).tag);
}

const _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// An item of an outermost list. The parser sees it as a list of its own.
class _TopItem extends StatelessWidget {
  const _TopItem({required this.parsed, required this.style});

  final ParsedBlock parsed;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final list = parsed.nodes.firstOrNull;
    final items = list is md.Element
        ? list.children?.whereType<md.Element>().toList()
        : null;
    if (items == null || items.isEmpty) return const SizedBox.shrink();
    return MarkdownListItem(
      items.first,
      number: parsed.block.number,
      depth: 0,
      style: style,
    );
  }
}

/// Blocks inside of a block: the paragraphs of a quote, what an item contains.
class MarkdownNodes extends StatelessWidget {
  const MarkdownNodes(
    this.nodes, {
    required this.style,
    this.depth = 0,
    super.key,
  });

  final List<md.Node> nodes;
  final TextStyle style;

  /// How many lists this is inside of.
  final int depth;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    var inline = <md.Node>[];
    void flush() {
      if (inline.any((node) => node.textContent.trim().isNotEmpty) ||
          inline.any((node) => node is md.Element)) {
        children.add(_paragraph(context, inline, style));
      }
      inline = [];
    }

    for (final node in nodes) {
      final block = node is md.Element ? _block(context, node) : null;
      if (block == null) {
        inline.add(node);
      } else {
        flush();
        children.add(block);
      }
    }
    flush();
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: depth > 0 ? FcSpace.x1 : FcSpace.x3,
      children: children,
    );
  }

  Widget? _block(BuildContext context, md.Element node) {
    final type = context.type;
    final children = node.children ?? const <md.Node>[];
    Widget heading(int level, TextStyle look) => Semantics(
      header: true,
      headingLevel: level,
      child: _paragraph(
        context,
        children,
        style.merge(look).copyWith(color: style.color),
      ),
    );

    return switch (node.tag) {
      'p' => _paragraph(context, children, style),
      'h1' => heading(1, type.title),
      'h2' => heading(2, type.heading),
      'h3' => heading(3, type.headline),
      'h4' || 'h5' || 'h6' => heading(
        int.parse(node.tag[1]),
        type.callout.copyWith(fontWeight: type.headline.fontWeight),
      ),
      'ul' || 'ol' => _list(node),
      'blockquote' => MarkdownQuote(
        text: node.textContent,
        child: MarkdownNodes(
          children,
          depth: depth,
          style: style.copyWith(color: context.colors.textSecondary),
        ),
      ),
      'div' => MarkdownNote(node, depth: depth, style: style),
      'pre' => FcCodeBlock(
        code: node.textContent.replaceFirst(RegExp(r'\n$'), ''),
        language: _languageOf(node),
      ),
      'hr' => Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
        child: ColoredBox(
          color: context.colors.line,
          child: SizedBox(height: context.fc.isApple ? 0.5 : 1),
        ),
      ),
      'table' => _table(context, node),
      _ => null,
    };
  }

  Widget _paragraph(
    BuildContext context,
    List<md.Node> nodes,
    TextStyle style,
  ) => MarkdownText(
    nodes,
    style: style,
    blockBuilder: (elements) => switch (elements.first) {
      final element when element.tag == MarkdownTag.mathBlock => Center(
        child: MarkdownFormula(
          element.textContent,
          display: true,
          style: style,
        ),
      ),
      final element when webPictureAddress(element) != null => WebPictures(
        elements,
        style: style,
      ),
      final element => MarkdownImage(element, style: style),
    },
  );

  Widget _list(md.Element list) {
    var number = list.tag == 'ol'
        ? int.tryParse(list.attributes['start'] ?? '') ?? 1
        : null;
    final items = <Widget>[];
    for (final item in list.children!.whereType<md.Element>()) {
      items.add(
        MarkdownListItem(item, number: number, depth: depth + 1, style: style),
      );
      if (number != null) number++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: FcSpace.x1,
      children: items,
    );
  }

  Widget _table(BuildContext context, md.Element table) {
    final rows = [
      for (final part in table.children!.whereType<md.Element>())
        ...part.children!.whereType<md.Element>(),
    ];
    final cells = context.type.callout.copyWith(color: style.color);
    List<Widget> build(md.Element row, TextStyle look) => [
      for (final cell in row.children!.whereType<md.Element>())
        MarkdownText(
          cell.children ?? const [],
          style: style.merge(look),
          align: _alignOf(cell),
        ),
    ];
    final view = FcTableView.rich(
      header: build(
        rows.first,
        cells.copyWith(fontWeight: context.type.headline.fontWeight),
      ),
      rows: [for (final row in rows.skip(1)) build(row, cells)],
      align: [
        for (final cell in rows.first.children!.whereType<md.Element>())
          _alignOf(cell),
      ],
    );
    // The first column stands where its language begins.
    return Directionality(
      textDirection: textDirectionOf(
        table.textContent,
        Directionality.of(context),
      ),
      child: view,
    );
  }

  static TextAlign _alignOf(md.Element cell) =>
      switch (cell.attributes['align']) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.start,
      };

  static String _languageOf(md.Element pre) {
    final code = pre.children?.firstOrNull;
    final name = code is md.Element ? code.attributes['class'] : null;
    return name?.replaceFirst('language-', '') ?? '';
  }
}
