import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../output/code_block.dart';
import '../output/table.dart';
import '../strings.dart';
import 'blocks.dart';
import 'direction.dart';
import 'heal.dart';
import 'math.dart';
import 'parser.dart';
import 'scope.dart';
import 'text.dart';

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
    return _ListItem(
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
      'blockquote' => _Quote(
        text: node.textContent,
        child: MarkdownNodes(
          children,
          depth: depth,
          style: style.copyWith(color: context.colors.textSecondary),
        ),
      ),
      'div' => _Note(node, depth: depth, style: style),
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
    blockBuilder: (element) => element.tag == MarkdownTag.mathBlock
        ? Center(
            child: MarkdownFormula(
              element.textContent,
              display: true,
              style: style,
            ),
          )
        : MarkdownImage(element, style: style),
  );

  Widget _list(md.Element list) {
    var number = list.tag == 'ol'
        ? int.tryParse(list.attributes['start'] ?? '') ?? 1
        : null;
    final items = <Widget>[];
    for (final item in list.children!.whereType<md.Element>()) {
      items.add(
        _ListItem(item, number: number, depth: depth + 1, style: style),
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
    return FcTableView.rich(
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

/// The marker hangs in its own column; lines and nested blocks align with the
/// text after it.
class _ListItem extends StatelessWidget {
  const _ListItem(
    this.item, {
    required this.number,
    required this.depth,
    required this.style,
  });

  final md.Element item;
  final int? number;
  final int depth;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final direction = textDirectionOf(
      item.textContent,
      Directionality.of(context),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final checked = _checked(item);
    final size = style.fontSize!;
    final Widget marker;
    if (checked != null) {
      marker = _Check(checked: checked, style: style);
    } else if (number != null) {
      marker = _MarkerText(
        '$number.',
        style: style.copyWith(
          color: context.colors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    } else {
      marker = _MarkerText(
        depth == 0 ? '•' : '–',
        style: style.copyWith(color: context.colors.textSecondary),
      );
    }
    // Wide enough for two digits, so that the text does not move when the list
    // reaches its tenth item.
    final width = scaler.scale(
      number == null || checked != null ? size : size * 1.35,
    );
    return Directionality(
      textDirection: direction,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: Align(
              alignment: number != null && checked == null
                  ? AlignmentDirectional.topEnd
                  : AlignmentDirectional.topStart,
              widthFactor: 1,
              heightFactor: 1,
              child: marker,
            ),
          ),
          SizedBox(width: checked != null ? FcSpace.x2 : 6),
          Expanded(
            child: MarkdownNodes(
              item.children ?? const [],
              style: style,
              depth: depth + 1,
            ),
          ),
        ],
      ),
    );
  }

  /// Null for an item without a box.
  static bool? _checked(md.Element item) {
    if (item.attributes['class'] != 'task-list-item') return null;
    md.Element? find(List<md.Node> nodes) {
      for (final node in nodes.whereType<md.Element>()) {
        if (node.tag == 'input') return node;
        if (node.tag == 'p') return find(node.children ?? const []);
      }
      return null;
    }

    return find(item.children ?? const [])?.attributes.containsKey('checked');
  }
}

class _MarkerText extends StatelessWidget {
  const _MarkerText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => RichText(
    text: TextSpan(text: text, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    selectionRegistrar: SelectionContainer.maybeOf(context),
    selectionColor: AgentTint.of(context).solid.withValues(alpha: 0.25),
  );
}

/// The box of a task. It shows a state; it cannot be tapped.
class _Check extends StatelessWidget {
  const _Check({required this.checked, required this.style});

  final bool checked;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.chatStrings;
    final tint = AgentTint.of(context);
    final size = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return Semantics(
      label: checked ? words.checked : words.unchecked,
      child: SizedBox(
        height: size * style.height!,
        child: Center(
          widthFactor: 1,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: checked ? tint.solid : null,
              shape: fc.shape.rounded(
                size * 0.28,
                side: checked
                    ? BorderSide.none
                    : BorderSide(color: fc.colors.outline, width: 1.5),
              ),
            ),
            child: SizedBox.square(
              dimension: size,
              child: checked
                  ? FcIconView(
                      FcIcon.check,
                      size: size * 0.75,
                      color: tint.onSolid,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _Quote extends StatelessWidget {
  const _Quote({required this.text, required this.child, this.color});

  /// Decides on which side the line stands.
  final String text;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: textDirectionOf(text, Directionality.of(context)),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: color ?? context.colors.line, width: 3),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: FcSpace.x3),
        child: child,
      ),
    ),
  );
}

/// `> [!NOTE]` and its relatives.
class _Note extends StatelessWidget {
  const _Note(this.node, {required this.depth, required this.style});

  final md.Element node;
  final int depth;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final type = node.attributes['class']?.split('-').last;
    final (title, icon, tone) = switch (type) {
      'tip' => (words.tip, FcIcon.star, FcTone.success),
      'important' => (words.important, FcIcon.info, FcTone.info),
      'warning' => (words.warning, FcIcon.warning, FcTone.danger),
      'caution' => (words.caution, FcIcon.warning, FcTone.danger),
      _ => (words.note, FcIcon.info, FcTone.info),
    };
    final ink = context.colors.tone(tone).ink;
    final look = context.type.callout.copyWith(
      color: ink,
      fontWeight: context.type.headline.fontWeight,
    );
    return _Quote(
      text: node.textContent,
      color: ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: FcSpace.x1,
        children: [
          Row(
            spacing: 6,
            children: [
              FcIconView(
                icon,
                color: ink,
                size: MediaQuery.textScalerOf(context).scale(look.fontSize!),
              ),
              Expanded(child: Text(title, style: look)),
            ],
          ),
          MarkdownNodes(node.children!.sublist(1), depth: depth, style: style),
        ],
      ),
    );
  }
}

/// A picture the callback of the text knows how to show, or its description.
class MarkdownImage extends StatelessWidget {
  const MarkdownImage(this.element, {required this.style, super.key});

  final md.Element element;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final address = Uri.tryParse(element.attributes['src'] ?? '');
    final description = _unescape(element.attributes['alt'] ?? '');
    if (address != null) {
      final image = MarkdownScope.of(context).image
          ?.call(context, address, description);
      if (image != null) return image;
    }
    final label = description.isNotEmpty
        ? description
        : context.chatStrings.image;
    return MarkdownText([
      if (address == null || element.attributes['src'] == pendingLink)
        md.Text(label)
      else
        md.Element.text('a', label, {'href': '$address'}),
    ], style: style);
  }

  /// The parser escapes this one attribute for HTML.
  static String _unescape(String text) => text
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}
