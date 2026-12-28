import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../controls/button.dart';
import '../controls/feedback/indicators.dart';
import '../controls/focus_mark.dart';
import '../controls/overlays/menu.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import '../material/motion.dart';
import 'bar_item.dart';
import 'destination_fade.dart';
import 'edge_frame.dart';
import 'layout.dart';
import 'pane_material.dart';
import 'shell.dart';
import 'shell_scope.dart';

/// The shell on Android: the short navigation bar of Material 3 Expressive, or a
/// rail at the start edge.
class MaterialShell extends StatelessWidget {
  const MaterialShell(this.frame, {super.key});

  final ShellFrame frame;

  @override
  Widget build(BuildContext context) {
    final navigation = frame.layout.navigation;
    final body = DestinationFade(selected: frame.selected, child: frame.body);
    final accessory = switch (frame.accessory) {
      null => null,
      final task => AccessoryStrip(task, atEdge: !navigation.atBottom),
    };
    if (navigation.atBottom) {
      return EdgeFrame.fixed(
        body: body,
        bottom: CoveredBar(
          cover: frame.cover,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ?accessory,
              _ShortBar(frame, beside: navigation == FcNavigation.wideBar),
            ],
          ),
        ),
      );
    }
    final ltr = Directionality.of(context) == TextDirection.ltr;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Rail(frame, wide: navigation == FcNavigation.wideRail),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeLeft: ltr,
            removeRight: !ltr,
            child: ColoredBox(
              color: MaterialPane.groundOf(context),
              child: EdgeFrame.fixed(
                // Side by side, each pane is a surface of its own.
                body: frame.layout.split
                    ? body
                    : MaterialPane(end: MaterialPane.gap, child: body),
                bottom: accessory,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 64 high. The label is below the icon, or beside it in a low, wide window.
class _ShortBar extends StatelessWidget {
  const _ShortBar(this.frame, {required this.beside});

  final ShellFrame frame;
  final bool beside;

  @override
  Widget build(BuildContext context) {
    final count = frame.destinations.length;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Semantics(
            role: SemanticsRole.tabBar,
            container: true,
            explicitChildNodes: true,
            child: Center(
              heightFactor: 1,
              // Material keeps the items together in a wide window: three take
              // 60 % of it, four 70 %, five 80 %.
              child: FractionallySizedBox(
                widthFactor: beside ? ((count + 3) / 10).clamp(0.5, 1.0) : 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 64),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, to) in frame.destinations.indexed)
                          Expanded(
                            child: NavItem(
                              icon: to.icon,
                              label: to.label,
                              badge: to.badge,
                              badgeLabel: to.badgeLabel,
                              selected: to.id == frame.selected,
                              place: MaterialLocalizations.of(
                                context,
                              ).tabLabel(tabIndex: index + 1, tabCount: count),
                              form: beside
                                  ? NavItemForm.beside
                                  : NavItemForm.stacked,
                              onTap: () => frame.onSelect(to.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 96 wide with labels below the icons, or 220 with labels beside them.
class _Rail extends StatelessWidget {
  const _Rail(this.frame, {required this.wide});

  final ShellFrame frame;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final form = wide ? NavItemForm.row : NavItemForm.stacked;
    final header = frame.header;
    final footer = frame.footer;
    return Material(
      color: MaterialPane.groundOf(context),
      child: SafeArea(
        left: Directionality.of(context) == TextDirection.ltr,
        right: Directionality.of(context) == TextDirection.rtl,
        child: SizedBox(
          width: frame.layout.navigation.width,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: FocusTraversalGroup(
              policy: FocusTraversalGroup.maybeOf(context),
              child: CustomScrollView(
                primary: false,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.only(
                      top: header == null ? 44 : FcSpace.x5,
                      bottom: FcSpace.x3,
                    ),
                    sliver: SliverList.list(
                      children: [
                        if (header != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              FcSpace.x5,
                              0,
                              FcSpace.x5,
                              FcSpace.x6,
                            ),
                            child: ValueListenableBuilder(
                              valueListenable: frame.action,
                              builder: (context, own, _) => _HeaderButton(
                                own ?? header,
                                onPressed: own?.onPressed == null
                                    ? null
                                    : () =>
                                          frame.action.value?.onPressed?.call(),
                                wide: wide,
                              ),
                            ),
                          ),
                        for (final to in frame.destinations)
                          Padding(
                            padding: const EdgeInsets.only(bottom: FcSpace.x1),
                            child: NavItem(
                              icon: to.icon,
                              label: to.label,
                              badge: to.badge,
                              badgeLabel: to.badgeLabel,
                              selected: to.id == frame.selected,
                              form: form,
                              onTap: () => frame.onSelect(to.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (footer != null)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: FcSpace.x3),
                          child: _footer(footer, form),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(FcBarItem footer, NavItemForm form) {
    Widget item(VoidCallback? onTap) => NavItem(
      icon: footer.icon,
      label: footer.label,
      badge: footer.badge,
      selected: footer.selected,
      form: form,
      onTap: onTap,
    );
    return footer.menu.isEmpty
        ? item(footer.onPressed)
        : FcMenu(
            actions: footer.menu,
            builder: (context, open) => item(footer.onPressed ?? open),
          );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton(this.item, {required this.wide, this.onPressed});

  final FcBarItem item;

  /// Instead of that of [item].
  final VoidCallback? onPressed;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    Widget button(VoidCallback? onTap) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: FocusMark(
        child: wide
            ? FloatingActionButton.extended(
                heroTag: null,
                elevation: 0,
                onPressed: onTap,
                icon: FcIconView(item.icon),
                label: WholeWords(item.label),
              )
            : FloatingActionButton(
                heroTag: null,
                elevation: 0,
                onPressed: onTap,
                tooltip: item.label,
                child: FcIconView(item.icon),
              ),
      ),
    );
    return item.menu.isEmpty
        ? button(onPressed ?? item.onPressed)
        : FcMenu(
            actions: item.menu,
            builder: (context, open) =>
                button(onPressed ?? item.onPressed ?? open),
          );
  }
}

/// How a destination is laid out.
enum NavItemForm {
  /// Icon in a pill, label below.
  stacked,

  /// Icon and label in one centered pill.
  beside,

  /// Icon and label in one pill at the start edge, a badge after the label.
  row,
}

/// A destination in a bar or a rail. The pill grows out of the icon on a spring
/// and the icon fills while it is selected.
class NavItem extends StatefulWidget {
  const NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.form,
    required this.onTap,
    this.badge = 0,
    this.badgeLabel,
    this.place,
    super.key,
  });

  final FcIcon icon;
  final String label;

  /// Which of the destinations it is, for screen readers: "Tab 1 of 4".
  final String? place;
  final int badge;
  final String? badgeLabel;
  final bool selected;
  final NavItemForm form;
  final VoidCallback? onTap;

  @override
  State<NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<NavItem> {
  final _pill = GlobalKey();

  Widget _icon(BuildContext context, double selected) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        FcIconView(
          widget.icon,
          size: 24,
          fill: selected.clamp(0, 1),
          color: widget.selected
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        ),
        if (widget.badge > 0 && widget.form != NavItemForm.row)
          PositionedDirectional(start: 13, top: -6, child: _badge()),
      ],
    );
  }

  /// It is read after the name.
  Widget _badge() => ExcludeSemantics(
    child: MediaQuery.withNoTextScaling(child: FcBadge(count: widget.badge)),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = context.type;
    final stacked = widget.form == NavItemForm.stacked;
    final label = WholeWords(
      widget.label,
      semanticsLabel: widget.badge == 0
          ? null
          : '${widget.label}, ${widget.badgeLabel ?? widget.badge}',
      maxLines: 1,
      style: (stacked ? type.caption : type.button).copyWith(
        letterSpacing: stacked ? 0.2 : null,
        fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
        color: widget.selected
            ? (stacked ? scheme.secondary : scheme.onSecondaryContainer)
            : scheme.onSurfaceVariant,
      ),
    );
    final content = SpringBuilder(
      value: widget.selected ? 1 : 0,
      move: FcMove.regular,
      builder: (context, t, _) {
        final icon = _icon(context, t);
        Widget pill(Widget child) => CustomPaint(
          key: _pill,
          painter: _PillPainter(scheme.secondaryContainer, t < 0 ? 0 : t),
          child: child,
        );
        return switch (widget.form) {
          NavItemForm.stacked => Column(
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x1,
            children: [
              pill(SizedBox(width: 56, height: 32, child: Center(child: icon))),
              label,
            ],
          ),
          NavItemForm.beside => pill(
            SizedBox(
              height: 40,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: widget.badge > 0 ? FcSpace.x3 : FcSpace.x1,
                  children: [
                    icon,
                    Flexible(child: label),
                  ],
                ),
              ),
            ),
          ),
          NavItemForm.row => pill(
            SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: FcSpace.x4,
                  end: FcSpace.x6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: FcSpace.x3,
                  children: [
                    icon,
                    Flexible(child: label),
                    // At the icon it would push this label out of line with the
                    // others.
                    if (widget.badge > 0) _badge(),
                  ],
                ),
              ),
            ),
          ),
        };
      },
    );
    return MergeSemantics(
      child: Semantics(
        role: SemanticsRole.tab,
        selected: widget.selected,
        hint: widget.place,
        child: FocusMark(
          gap: MaterialOutline.inside,
          child: _PillInk(
            pill: _pill,
            onTap: widget.onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: widget.form == NavItemForm.row ? 0 : 6,
                horizontal: widget.form == NavItemForm.row ? FcSpace.x5 : 0,
              ),
              child: widget.form == NavItemForm.row
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      heightFactor: 1,
                      child: content,
                    )
                  : Center(heightFactor: 1, child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// The whole item takes the tap, the ink stays inside of the pill.
class _PillInk extends InkResponse {
  const _PillInk({required this.pill, super.onTap, super.child})
    : super(
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        customBorder: const StadiumBorder(),
      );

  final GlobalKey pill;

  @override
  RectCallback? getRectCallback(RenderBox referenceBox) => () {
    final box = pill.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) {
      return Offset.zero & referenceBox.size;
    }
    return box.localToGlobal(Offset.zero, ancestor: referenceBox) & box.size;
  };
}

class _PillPainter extends CustomPainter {
  const _PillPainter(this.color, this.t);

  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: size.width * (0.4 + 0.6 * t),
          height: size.height,
        ),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = color.withValues(alpha: color.a * t.clamp(0, 1)),
    );
  }

  @override
  bool shouldRepaint(_PillPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.color != color;
}

/// The running task, above the navigation bar or at the bottom of the content.
class AccessoryStrip extends StatelessWidget {
  const AccessoryStrip(this.task, {required this.atEdge, super.key});

  final FcAccessory task;

  /// Nothing is below it, so it keeps clear of the system's gesture area.
  final bool atEdge;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final action = task.action;
    final strip = Align(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FcSpace.x3,
            vertical: FcSpace.x2,
          ),
          child: FocusMark(
            child: Material(
              color: colors.accentContainer,
              shape: fc.shape.rounded(fc.shape.card),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: task.onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: IconTheme.merge(
                    data: IconThemeData(color: colors.onAccentContainer),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: colors.onAccentContainer),
                      child: Row(
                        children: [
                          const SizedBox(width: FcSpace.x4),
                          if (task.icon case final icon?) ...[
                            FcIconView(icon),
                            const SizedBox(width: FcSpace.x3),
                          ],
                          Expanded(child: AccessoryText(task)),
                          if (action != null)
                            FcIconButton(
                              icon: action.icon,
                              label: action.label,
                              onPressed: action.onPressed,
                              menu: action.menu,
                            ),
                          const SizedBox(width: FcSpace.x1),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return atEdge ? SafeArea(top: false, child: strip) : strip;
  }
}

/// Title and subtitle of a running task, one line each.
class AccessoryText extends StatelessWidget {
  const AccessoryText(this.task, {super.key});

  final FcAccessory task;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WholeWords(
          task.title,
          maxLines: 1,
          style: type.callout.copyWith(fontWeight: FontWeight.w600),
        ),
        if (task.subtitle case final subtitle?)
          WholeWords(subtitle, maxLines: 1, style: type.footnote),
      ],
    );
  }
}
