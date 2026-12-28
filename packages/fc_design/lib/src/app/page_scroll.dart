import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/fields/text_field.dart';
import '../foundation/metrics.dart';
import '../foundation/sliver_group.dart';
import '../foundation/theme.dart';
import 'bar_apple.dart';
import 'bar_material.dart';
import 'focus_order.dart';
import 'page.dart';
import 'refresh_apple.dart';
import 'refresh_material.dart';
import 'strings.dart';

/// The scroll view of a page made from slivers: large title, search field,
/// content, and the space covered by bars at both ends.
class PageScroll extends StatelessWidget {
  const PageScroll(this.parts, {required this.controller, super.key});

  final PageParts parts;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    final page = parts.page;
    final insets = MediaQuery.paddingOf(context);
    final onRefresh = page.onRefresh;
    final search = page.search;
    // The flexible bar of Android is part of the content and covers the status
    // bar itself.
    final flexible = !apple && page.largeTitle;
    final fab = parts.fab == null ? 0.0 : FcSpace.x12 * 2;

    Widget scroll = CustomScrollView(
      controller: controller,
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (apple && onRefresh != null)
          AppleRefresh(onRefresh: onRefresh, top: insets.top),
        if (flexible)
          FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: FlexibleBar(parts, top: insets.top),
          )
        else
          SliverPadding(padding: EdgeInsets.only(top: insets.top)),
        _Inset(
          insets: insets,
          maxWidth:
              page.maxWidth ?? (page.grouped ? _groupWidth(context) : null),
          sliver: FcSliverGroup(
            slivers: [
              if (apple && page.largeTitle)
                SliverToBoxAdapter(
                  child: AppleLargeTitle(parts, key: parts.titleKey),
                ),
              if (search != null)
                SliverToBoxAdapter(
                  child: _SearchField(search, margin: parts.marginOf(context)),
                ),
              SliverSemantics(
                // Whoever does not see the page cannot pull it. A screen reader
                // meets a button here, after the title.
                container: onRefresh != null,
                explicitChildNodes: onRefresh != null,
                button: onRefresh == null ? null : true,
                label: onRefresh == null ? null : context.strings.refresh,
                onTap: onRefresh,
                sliver: FcSliverGroup(slivers: page.slivers!),
              ),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: insets.bottom + FcSpace.x4 + fab),
        ),
      ],
    );
    scroll = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: scroll,
    );
    if (apple) return AppleScrollbar(controller: controller, child: scroll);
    if (flexible) {
      // What has scrolled away is higher than the bar and still comes after it.
      scroll = FocusTraversalGroup(
        policy: OrderedTraversalPolicy(requestFocusCallback: FcFocusOrder.move),
        child: scroll,
      );
    }
    if (onRefresh == null) return scroll;
    return MaterialRefresh(
      onRefresh: onRefresh,
      top: flexible ? insets.top + FlexibleBar.collapsed : insets.top,
      child: scroll,
    );
  }

  static double _groupWidth(BuildContext context) =>
      FcSpace.form + 2 * FcWidth.of(context).margin;
}

/// Keeps content clear of a sidebar or a notch, and centers it when it is not
/// meant to fill the width.
class _Inset extends StatelessWidget {
  const _Inset({
    required this.insets,
    required this.maxWidth,
    required this.sliver,
  });

  final EdgeInsets insets;
  final double? maxWidth;
  final Widget sliver;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final room = constraints.crossAxisExtent - insets.left - insets.right;
      final side = maxWidth == null ? 0.0 : math.max(0, (room - maxWidth!) / 2);
      return SliverPadding(
        padding: EdgeInsets.only(
          left: insets.left + side,
          right: insets.right + side,
        ),
        sliver: sliver,
      );
    },
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField(this.search, {required this.margin});

  final FcPageSearch search;
  final double margin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(margin, 0, margin, FcSpace.x3),
    child: FcSearchField(
      hint: search.hint,
      controller: search.controller,
      onChanged: search.onChanged,
      onSubmitted: search.onSubmitted,
    ),
  );
}
