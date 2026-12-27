import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'code_block.dart';

/// Rows and columns. Fits the width by breaking lines as long as the columns stay
/// readable, and scrolls sideways when they would not.
class FcTableView extends StatelessWidget {
  /// A table of plain text, as tools return it.
  FcTableView({
    required List<String> columns,
    required List<List<String>> rows,
    this.align = const [],
    this.label,
    super.key,
  }) : header = [for (final text in columns) Text(text)],
       rows = [
         for (final row in rows)
           [
             for (var i = 0; i < columns.length; i++)
               Text(i < row.length ? row[i] : ''),
           ],
       ];

  /// A table of anything. Every row has as many cells as [header].
  const FcTableView.rich({
    required this.header,
    required this.rows,
    this.align = const [],
    this.label,
    super.key,
  });

  final List<Widget> header;
  final List<List<Widget>> rows;

  /// Per column; columns without an entry begin at the start.
  final List<TextAlign> align;

  /// For screen readers, what the table is about.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final hairline = BorderSide(
      color: fc.colors.line,
      width: fc.isApple ? 0.5 : 1,
    );
    final radius = Radius.circular(fc.shape.well);
    final headStyle = fc.type.footnote.copyWith(
      color: fc.colors.textSecondary,
      fontWeight: FontWeight.w600,
    );
    final cellStyle = fc.type.callout.copyWith(color: fc.colors.text);

    Widget cell(Widget child, int column, TextStyle style) {
      final alignment = column < align.length ? align[column] : TextAlign.start;
      return DefaultTextStyle.merge(
        style: style,
        textAlign: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FcSpace.x3,
            vertical: 9,
          ),
          child: Align(
            alignment: switch (alignment) {
              TextAlign.center => Alignment.topCenter,
              TextAlign.right => Alignment.topRight,
              TextAlign.left => Alignment.topLeft,
              TextAlign.end => AlignmentDirectional.topEnd,
              _ => AlignmentDirectional.topStart,
            },
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      label: label ?? context.chatStrings.table,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: fc.shape.rounded(fc.shape.well, side: hairline),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => SideScroll(
            direction: Directionality.of(context),
            child: Table(
              defaultColumnWidth: const FlexColumnWidth(),
              columnWidths: {
                for (var i = 0; i < header.length; i++)
                  i: _FittedColumn(i, constraints.maxWidth),
              },
              border: TableBorder(horizontalInside: hairline),
              children: [
                TableRow(
                  decoration: BoxDecoration(
                    color: fc.colors.well,
                    borderRadius: BorderRadius.vertical(top: radius),
                  ),
                  children: [
                    for (final (index, child) in header.indexed)
                      cell(child, index, headStyle),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final (index, child) in row.indexed)
                        cell(child, index, cellStyle),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A column whose width depends on what the other columns need.
class _FittedColumn extends TableColumnWidth {
  const _FittedColumn(this.index, this.available);

  final int index;
  final double available;

  /// Lines longer than this are hard to read next to others.
  static const _widest = 320.0;

  /// Below this a column of text falls apart into single words.
  static const _narrowest = 88.0;

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      maxIntrinsicWidth(cells, containerWidth);

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    final table = cells.first.parent! as RenderTable;
    final wanted = <double>[];
    final needed = <double>[];
    for (var x = 0; x < table.columns; x++) {
      var most = 0.0;
      var least = 0.0;
      for (final cell in table.column(x)) {
        most = math.max(most, cell.getMaxIntrinsicWidth(double.infinity));
        least = math.max(least, cell.getMinIntrinsicWidth(double.infinity));
      }
      final natural = math.min(most, math.max(_widest, least));
      wanted.add(natural);
      needed.add(math.max(least, math.min(natural, _narrowest)));
    }
    final total = wanted.fold(0.0, (sum, width) => sum + width);
    if (total <= available) {
      return wanted[index] + (available - total) / wanted.length;
    }
    final least = needed.fold(0.0, (sum, width) => sum + width);
    if (least <= available) {
      // Every column gives up the same share of what it does not need.
      final share = (available - least) / (total - least);
      return needed[index] + (wanted[index] - needed[index]) * share;
    }
    return math.max(needed[index], math.min(wanted[index], available * 0.6));
  }

  @override
  bool operator ==(Object other) =>
      other is _FittedColumn &&
      other.index == index &&
      other.available == available;

  @override
  int get hashCode => Object.hash(index, available);
}
