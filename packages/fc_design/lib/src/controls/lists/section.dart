import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/direction.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/sliver_group.dart';
import '../../foundation/theme.dart';
import 'row_scope.dart';

/// A group of rows with an optional header and footer.
///
/// Brings its own margins: the ones of the screen at the sides, and enough space
/// above to stand below another section. Belongs on a page with `grouped: true`.
class FcSection extends StatelessWidget {
  const FcSection({
    required this.children,
    this.header,
    this.footer,
    this.trailing,
    this.margin,
    super.key,
  });

  final String? header;
  final String? footer;

  /// At the end of the header: a small button, a status.
  final Widget? trailing;

  /// `FcRow`, `FcSwitchRow`, `FcCheckRow`, `FcFieldRow`, `FcButtonRow`, `FcSwipe`
  /// around one of them, or `FcRowSurface` for anything else.
  final List<Widget> children;

  /// Space around the group. Null for the usual one.
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) => Padding(
    padding:
        margin ??
        _margin(context, header: header != null, button: trailing != null),
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        // Or a screen reader hears all of it as the heading. Flutter 3 loses the place
        // of a header with a node of its own when a page covers it, and stops.
        child: Semantics(
          explicitChildNodes: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (header != null || trailing != null)
                _Header(header ?? '', trailing: trailing),
              for (final (index, child) in children.indexed)
                RowScope(
                  key: _keyFor(child),
                  first: index == 0,
                  last: index == children.length - 1,
                  child: child,
                ),
              if (footer case final footer?) _Footer(footer),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Like [FcSection] for many rows, which are built when they come into view.
/// Belongs into the slivers of a page.
class FcSliverSection extends StatelessWidget {
  const FcSliverSection({
    required this.itemCount,
    required this.itemBuilder,
    this.header,
    this.footer,
    this.trailing,
    this.margin,
    this.findChildIndexCallback,
    super.key,
  });

  final String? header;
  final String? footer;

  /// At the end of the header: a small button, a status.
  final Widget? trailing;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// Keeps the state of rows that move. Rows then need a local key, which is what
  /// this gets.
  final int? Function(Key key)? findChildIndexCallback;

  /// Space around the group. Null for the usual one.
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) => _SliverColumn(
    padding:
        (margin ??
                _margin(
                  context,
                  header: header != null,
                  button: trailing != null,
                ))
            .resolve(Directionality.of(context)),
    sliver: FcSliverGroup(
      slivers: [
        if (header != null || trailing != null)
          SliverToBoxAdapter(child: _Header(header ?? '', trailing: trailing)),
        SliverList.builder(
          itemCount: itemCount,
          findChildIndexCallback: findChildIndexCallback,
          itemBuilder: (context, index) {
            final child = itemBuilder(context, index);
            return RowScope(
              key: _keyFor(child),
              first: index == 0,
              last: index == itemCount - 1,
              child: child,
            );
          },
        ),
        if (footer case final footer?)
          SliverToBoxAdapter(child: _Footer(footer)),
      ],
    ),
  );
}

/// The key that keeps the state of a row when it moves. A global key may only be
/// used once, and works from inside as well.
Key? _keyFor(Widget child) => child.key is GlobalKey ? null : child.key;

EdgeInsetsGeometry _margin(
  BuildContext context, {
  required bool header,
  required bool button,
}) {
  final apple = context.fc.isApple;
  return EdgeInsets.fromLTRB(
    FcWidth.of(context).margin,
    // A header brings some space of its own.
    switch ((apple, header)) {
          (true, _) => FcSpace.x6,
          (false, _) => FcSpace.x4,
        } -
        // The target of the button is higher than the header.
        (button ? FcSpace.x3 : 0),
    FcWidth.of(context).margin,
    0,
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final title = Semantics(
      header: true,
      child: NaturalText.label(
        text,
        style: fc.isApple
            ? fc.type.headline.copyWith(color: fc.colors.textSecondary)
            : fc.type.button.copyWith(color: fc.colors.accent),
      ),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: FcSpace.x4,
        end: trailing == null ? FcSpace.x4 : FcSpace.x1,
        bottom: trailing == null ? FcSpace.x2 : 0,
      ),
      child: hasLargeText(context) && trailing != null
          // The button goes below words that need the whole line.
          ? SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [title, trailing!],
              ),
            )
          : Row(
              spacing: FcSpace.x2,
              children: [
                Expanded(child: title),
                ?trailing,
              ],
            ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(FcSpace.x4, FcSpace.x2, FcSpace.x4, 0),
      child: NaturalText.label(
        text,
        style: fc.type.footnote.copyWith(color: fc.colors.textSecondary),
      ),
    );
  }
}

/// Pads its sliver, and centers it when there is more room than a group of rows
/// needs. A widget that reads the width would build again on every scrolled pixel.
class _SliverColumn extends SingleChildRenderObjectWidget {
  const _SliverColumn({required this.padding, required Widget sliver})
    : super(child: sliver);

  final EdgeInsets padding;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSliverColumn(padding);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverColumn renderObject,
  ) => renderObject.padding = padding;
}

class _RenderSliverColumn extends RenderSliverEdgeInsetsPadding {
  _RenderSliverColumn(this._padding);

  EdgeInsets _padding;

  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsLayout();
  }

  @override
  EdgeInsets? get resolvedPadding {
    final spare =
        constraints.crossAxisExtent - _padding.horizontal - FcSpace.form;
    if (spare <= 0) return _padding;
    return _padding + EdgeInsets.symmetric(horizontal: spare / 2);
  }
}
