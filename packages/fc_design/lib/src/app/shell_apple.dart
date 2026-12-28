import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/button.dart';
import '../controls/feedback/indicators.dart';
import '../controls/overlays/menu.dart';
import '../controls/pressable.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import 'bar_apple.dart';
import 'bar_item.dart';
import 'edge_frame.dart';
import 'layout.dart';
import 'shell.dart';
import 'shell_scope.dart';
import 'strings.dart';

/// The shell on iOS where the system does not draw it: opaque bars with a
/// hairline.
class AppleShell extends StatelessWidget {
  const AppleShell(this.frame, {super.key});

  final ShellFrame frame;

  @override
  Widget build(BuildContext context) {
    final accessory = switch (frame.accessory) {
      null => null,
      final task => AppleAccessory(
        task,
        atEdge: !frame.layout.navigation.atBottom,
      ),
    };
    switch (frame.layout.navigation) {
      case FcNavigation.sidebar:
        final ltr = Directionality.of(context) == TextDirection.ltr;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: FcNavigation.sidebar.width, child: _Sidebar(frame)),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: ltr,
                removeRight: !ltr,
                child: EdgeFrame.fixed(body: frame.body, bottom: accessory),
              ),
            ),
          ],
        );
      case FcNavigation.topBar:
        return EdgeFrame.fixed(
          top: _TopTabs(frame),
          body: frame.body,
          bottom: accessory,
        );
      case _:
        return EdgeFrame.fixed(
          body: frame.body,
          bottom: CoveredBar(
            cover: frame.cover,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [?accessory, _TabBar(frame)],
            ),
          ),
        );
    }
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar(this.frame);

  final ShellFrame frame;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.raised,
        border: Border(top: BorderSide(color: colors.line, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Semantics(
          role: SemanticsRole.tabBar,
          container: true,
          explicitChildNodes: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 49),
            child: Row(
              children: [
                for (final to in frame.destinations)
                  Expanded(
                    child: _Tab(
                      to,
                      selected: to.id == frame.selected,
                      onTap: () => frame.onSelect(to.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.to, {required this.selected, required this.onTap});

  final FcDestination to;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = selected ? colors.accent : colors.textSecondary;
    return MergeSemantics(
      child: Semantics(
        role: SemanticsRole.tab,
        selected: selected,
        button: true,
        onTap: onTap,
        child: Pressable(
          onTap: onTap,
          builder: (context, state) => FocusRing(
            visible: state.focused,
            radius: context.fc.shape.well,
            child: Padding(
              padding: const EdgeInsets.only(top: 7, bottom: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      FcIconView(
                        to.icon,
                        size: 25,
                        fill: selected ? 1 : 0,
                        color: color,
                      ),
                      PositionedDirectional(
                        start: 15,
                        top: -5,
                        // It is read after the name.
                        child: ExcludeSemantics(
                          child: MediaQuery.withNoTextScaling(
                            child: FcBadge(count: to.badge),
                          ),
                        ),
                      ),
                    ],
                  ),
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: WholeWords(
                      to.label,
                      semanticsLabel: to.badge == 0
                          ? null
                          : '${to.label}, ${to.badgeLabel ?? to.badge}',
                      maxLines: 1,
                      style: context.type.micro.copyWith(
                        color: color,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.12,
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
}

/// The tabs as words in the middle of the top edge, like on iPad.
class _TopTabs extends StatelessWidget {
  const _TopTabs(this.frame);

  final ShellFrame frame;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wide = frame.layout.width >= FcWidth.expanded;
    return ColoredBox(
      color: colors.raised,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              SizedBox(
                width: 60,
                child: wide ? _SidebarToggle(frame.onToggleSidebar) : null,
              ),
              Expanded(
                child: Center(
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: colors.fill,
                      shape: const StadiumBorder(),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _WordTab._gap,
                      ),
                      child: Semantics(
                        role: SemanticsRole.tabBar,
                        container: true,
                        explicitChildNodes: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final to in frame.destinations)
                              Flexible(
                                child: _WordTab(
                                  to,
                                  selected: to.id == frame.selected,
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
              const SizedBox(width: 60),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarToggle extends StatelessWidget {
  const _SidebarToggle(this.onTap);

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AppleBarTarget(
    label: context.strings.sidebar,
    onTap: onTap,
    child: Icon(
      CupertinoIcons.sidebar_left,
      size: 23,
      color: context.colors.accent,
    ),
  );
}

class _WordTab extends StatelessWidget {
  const _WordTab(this.to, {required this.selected, required this.onTap});

  final FcDestination to;
  final bool selected;
  final VoidCallback onTap;

  /// Between the capsule and the one inside of it. A finger may be there too.
  static const double _gap = 3;
  static const double _height = 38;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MergeSemantics(
      child: Semantics(
        role: SemanticsRole.tab,
        selected: selected,
        button: true,
        onTap: onTap,
        child: Pressable(
          onTap: onTap,
          builder: (context, state) => Padding(
            padding: const EdgeInsets.symmetric(vertical: _gap),
            child: FocusRing(
              visible: state.focused,
              radius: _height / 2,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: selected ? colors.raised : null,
                  shape: const StadiumBorder(),
                  shadows: selected
                      ? [BoxShadow(color: colors.shadow, blurRadius: 4)]
                      : null,
                ),
                child: Container(
                  height: _height,
                  padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: FcSpace.x2,
                    children: [
                      Flexible(
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.3,
                          child: WholeWords(
                            to.label,
                            maxLines: 1,
                            style: context.type.callout.copyWith(
                              fontWeight: FontWeight.w600,
                              color: selected ? colors.accent : colors.text,
                            ),
                          ),
                        ),
                      ),
                      if (to.badge > 0)
                        FcBadge(count: to.badge, label: to.badgeLabel),
                    ],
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

class _Sidebar extends StatelessWidget {
  const _Sidebar(this.frame);

  final ShellFrame frame;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.groupedPage,
        border: BorderDirectional(
          end: BorderSide(color: colors.line, width: 0.5),
        ),
      ),
      child: SafeArea(
        left: Directionality.of(context) == TextDirection.ltr,
        right: Directionality.of(context) == TextDirection.rtl,
        child: FocusTraversalGroup(
          policy: FocusTraversalGroup.maybeOf(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2),
                child: SizedBox(
                  height: 52,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _SidebarToggle(frame.onToggleSidebar),
                      if (frame.header case final header?)
                        FcIconButton(
                          icon: header.icon,
                          label: header.label,
                          onPressed: header.onPressed,
                          menu: header.menu,
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  primary: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: FcSpace.x3,
                    vertical: FcSpace.x2,
                  ),
                  children: [
                    for (final to in frame.destinations)
                      _SidebarRow(
                        icon: to.icon,
                        label: to.label,
                        badge: to.badge,
                        badgeLabel: to.badgeLabel,
                        selected: to.id == frame.selected,
                        isTab: true,
                        onTap: () => frame.onSelect(to.id),
                      ),
                  ],
                ),
              ),
              if (frame.footer case final footer?)
                Padding(
                  padding: const EdgeInsets.all(FcSpace.x3),
                  child: _footer(footer),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(FcBarItem footer) {
    Widget row(VoidCallback? onTap) => _SidebarRow(
      icon: footer.icon,
      label: footer.label,
      badge: footer.badge,
      selected: footer.selected,
      onTap: onTap,
    );
    return footer.menu.isEmpty
        ? row(footer.onPressed)
        : FcMenu(
            actions: footer.menu,
            builder: (context, open) => row(footer.onPressed ?? open),
          );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.badgeLabel,
    this.isTab = false,
  });

  final FcIcon icon;
  final String label;
  final int badge;
  final String? badgeLabel;
  final bool selected;
  final bool isTab;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return MergeSemantics(
      child: Semantics(
        role: isTab ? SemanticsRole.tab : null,
        selected: isTab ? selected : null,
        button: true,
        onTap: onTap,
        child: Pressable(
          onTap: onTap,
          builder: (context, state) => FocusRing(
            visible: state.focused,
            radius: fc.shape.well,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: selected
                    ? colors.fill
                    : state.pressed || state.hovered
                    ? colors.pressed
                    : null,
                shape: fc.shape.rounded(fc.shape.well),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: FcIconView(icon, size: 22, color: colors.accent),
                      ),
                      const SizedBox(width: FcSpace.x3),
                      Expanded(
                        child: WholeWords(
                          label,
                          maxLines: 1,
                          style: selected ? fc.type.headline : fc.type.body,
                        ),
                      ),
                      if (badge > 0) FcBadge(count: badge, label: badgeLabel),
                    ],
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

/// The running task above the tab bar.
class AppleAccessory extends StatelessWidget {
  const AppleAccessory(this.task, {required this.atEdge, super.key});

  final FcAccessory task;

  /// Nothing is below it, so it keeps clear of the home indicator.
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
            horizontal: FcSpace.x2,
            vertical: FcSpace.x2,
          ),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.raised,
              shape: fc.shape.rounded(
                fc.shape.field,
                side: BorderSide(color: colors.line, width: 0.5),
              ),
              shadows: [
                BoxShadow(
                  color: colors.shadow,
                  blurRadius: FcSpace.x4,
                  offset: const Offset(0, FcSpace.x1),
                ),
              ],
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      onTap: task.onTap,
                      child: Pressable(
                        onTap: task.onTap,
                        builder: (context, state) => FocusRing(
                          visible: state.focused,
                          radius: fc.shape.field,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FcSpace.x3,
                              vertical: 6,
                            ),
                            child: Row(
                              spacing: FcSpace.x3,
                              children: [
                                if (task.icon case final icon?)
                                  FcIconView(
                                    icon,
                                    size: 22,
                                    color: colors.accent,
                                  ),
                                Expanded(child: _Words(task)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (action != null)
                    FcIconButton(
                      icon: action.icon,
                      label: action.label,
                      onPressed: action.onPressed,
                      menu: action.menu,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return atEdge ? SafeArea(top: false, child: strip) : strip;
  }
}

class _Words extends StatelessWidget {
  const _Words(this.task);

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
          WholeWords(
            subtitle,
            maxLines: 1,
            style: type.footnote.copyWith(color: context.colors.textSecondary),
          ),
      ],
    );
  }
}
