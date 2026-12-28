import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../controls/identity/agent_orb.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../native/chrome_spec.dart';
import '../native/glass_surface.dart';
import '../native/native_chrome.dart';

/// Draws roughly what iOS 26 draws, for pictures made in tests.
///
/// Nothing in the app uses it: there the bars are UIKit's. Sizes are measured
/// from iOS, but refraction, highlights and the morphing of glass are missing, so
/// it says whether a screen is well composed and nothing about the glass itself.
class GlassBarsStandIn extends StatelessWidget {
  const GlassBarsStandIn({required this.child, super.key});

  final Widget child;

  /// Whether [context] is in one of the bars and not in the app behind them.
  static bool isBar(BuildContext context) =>
      context.findAncestorWidgetOfExactType<_Bars>() != null;

  static Widget _glassView(BuildContext context, double radius) =>
      _Glass(radius: radius, child: const SizedBox.expand());

  @override
  Widget build(BuildContext context) {
    final chrome = NativeChromeScope.maybeOf(context);
    if (chrome == null) return child;
    return ValueListenableBuilder(
      valueListenable: chrome.spec,
      builder: (context, spec, child) {
        final media = MediaQuery.of(context);
        final frame = _Frame(spec, media, Directionality.of(context));
        return Stack(
          fit: StackFit.expand,
          children: [
            // UIKit reports its bars as safe area.
            MediaQuery(
              data: media.copyWith(
                padding: frame.insets.copyWith(
                  bottom: math.max(
                    0,
                    frame.insets.bottom - media.viewInsets.bottom,
                  ),
                ),
                viewPadding: frame.insets,
              ),
              child: GlassViewScope(builder: _glassView, child: child!),
            ),
            if (spec.visible || spec.shaded)
              ExcludeSemantics(
                // Touches go to the scrim of the sheet then.
                child: IgnorePointer(
                  ignoring: spec.shaded,
                  child: _Bars(spec: spec, frame: frame),
                ),
              ),
            ValueListenableBuilder(
              valueListenable: chrome.shade,
              builder: (context, shade, _) => shade == null
                  ? const SizedBox.shrink()
                  : Positioned(
                      left: shade.left,
                      width: shade.width,
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: ColoredBox(color: shade.color),
                      ),
                    ),
            ),
          ],
        );
      },
      child: child,
    );
  }
}

/// Where UIKit puts its bars, and what they cover.
class _Frame {
  _Frame(this.spec, MediaQueryData media, this.direction)
    : window = media.size,
      safe = media.viewPadding;

  final ChromeSpec spec;
  final Size window;
  final EdgeInsets safe;
  final TextDirection direction;

  static const double sidebarWidth = 280;

  bool get wide => window.width >= 600;

  /// Like UIKit, which has no sidebar in a narrow window whatever we ask for.
  bool get sidebar =>
      wide &&
      (spec.shell?.sidebar ?? false) &&
      (spec.shell?.sidebarShown ?? false);
  bool get tabs => spec.shell != null && !sidebar && !spec.shell!.hidden;
  bool get topTabs => tabs && wide;
  bool get accessory => spec.shell?.accessory != null && tabs;

  /// The row of the navigation bar.
  double get barTop => safe.top + (topTabs ? 50 : 0);

  EdgeInsets get insets {
    final side = sidebar ? sidebarWidth + 10.0 : 0.0;
    final ltr = direction == TextDirection.ltr;
    return EdgeInsets.only(
      top: barTop + (spec.columns.isEmpty ? 0 : 54),
      left: math.max(safe.left, ltr ? side : 0),
      right: math.max(safe.right, ltr ? 0 : side),
      bottom: tabs && !topTabs
          ? 83.0 + (accessory ? 56 : 0)
          : safe.bottom + (accessory ? 60 : 0),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.spec, required this.frame});

  final ChromeSpec spec;
  final _Frame frame;

  @override
  Widget build(BuildContext context) {
    final shell = spec.shell;
    return Stack(
      children: [
        for (final column in spec.columns)
          PositionedDirectional(
            start: column.start ?? 0,
            width: column.width ?? frame.window.width,
            top: 0,
            height: frame.barTop + 54,
            child: _Column(
              column,
              top: frame.barTop,
              // The first column begins below the sidebar.
              inset: (column.start ?? 0) == 0 && frame.sidebar
                  ? math.min(
                      _Frame.sidebarWidth + 10,
                      // Until the page knows about the sidebar.
                      (column.width ?? frame.window.width) - 200,
                    )
                  : 0,
            ),
          ),
        if (shell != null && frame.topTabs)
          Positioned(
            top: frame.safe.top + 4,
            left: 0,
            right: 0,
            child: Center(child: _TopTabs(shell)),
          ),
        if (shell != null && frame.tabs && !frame.topTabs)
          Positioned(
            left: 21,
            right: 21,
            bottom: 21,
            child: Column(
              spacing: 8,
              children: [
                if (shell.accessory case final accessory?)
                  _Accessory(accessory),
                _TabBar(shell),
              ],
            ),
          ),
        if (shell != null && frame.sidebar)
          PositionedDirectional(
            start: 10,
            top: 10,
            bottom: 10,
            width: _Frame.sidebarWidth - 10,
            child: _Sidebar(shell, top: frame.safe.top),
          ),
      ],
    );
  }
}

/// A blurred, tinted, lit piece of glass.
class _Glass extends StatelessWidget {
  const _Glass({
    required this.child,
    this.radius = 999,
    this.tint,
    this.opacity = 0.62,
  });

  final Widget child;
  final double radius;
  final Color? tint;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(radius),
    );
    final fill = colors.isDark
        ? const Color(0xFF2A2A2D)
        : const Color(0xFFFFFFFF);
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: [
          BoxShadow(
            color: const Color(0xFF000000)
                .withValues(alpha: colors.isDark ? 0.4 : 0.1),
            blurRadius: 24,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: tint ?? fill.withValues(alpha: opacity),
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(radius),
                side: BorderSide(
                  color: const Color(0xFFFFFFFF)
                      .withValues(alpha: colors.isDark ? 0.16 : 0.7),
                  width: 0.7,
                ),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _Symbol extends StatelessWidget {
  const _Symbol(
    this.name, {
    required this.size,
    required this.color,
    this.filled = false,
  });

  final String name;
  final bool filled;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => FcIconView(
    FcIcon.values.firstWhere(
      (icon) => icon.sfSymbol == name,
      orElse: () => FcIcon.help,
    ),
    size: size,
    fill: filled ? 1 : 0,
    color: color,
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.count, {required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (count > 0)
        PositionedDirectional(
          start: 15,
          top: -6,
          child: Container(
            height: 18,
            constraints: const BoxConstraints(minWidth: 18),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: context.colors.tone(FcTone.needsYou).solid,
              shape: const StadiumBorder(),
            ),
            child: Text(
              '$count',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 12,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: context.colors.tone(FcTone.needsYou).onSolid,
              ),
            ),
          ),
        ),
    ],
  );
}

class _TabBar extends StatelessWidget {
  const _TabBar(this.shell);

  final ChromeShell shell;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final plain = shell.tabs.where((tab) => !tab.search).toList();
    final search = shell.tabs.where((tab) => tab.search).firstOrNull;
    return Row(
      spacing: 10,
      children: [
        Expanded(
          child: _Glass(
            child: SizedBox(
              height: 62,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(
                  children: [
                    for (final tab in plain)
                      Expanded(
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: tab.id == shell.selected
                                ? colors.fill
                                : null,
                            shape: const StadiumBorder(),
                          ),
                          child: _Tab(tab, selected: tab.id == shell.selected),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (search != null)
          _Glass(
            child: SizedBox.square(
              dimension: 62,
              child: Center(
                child: _Symbol(
                  search.symbol,
                  size: 25,
                  color: search.id == shell.selected
                      ? colors.accent
                      : colors.text,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(this.tab, {required this.selected});

  final ChromeTab tab;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = selected ? context.colors.accent : context.colors.text;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 1,
      children: [
        // UIKit fills the symbols of a tab bar, also those not selected.
        _Badge(
          tab.badge,
          child: _Symbol(tab.symbol, size: 25, filled: true, color: color),
        ),
        Text(
          tab.title,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 10,
            height: 1.2,
            letterSpacing: 0.12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _TopTabs extends StatelessWidget {
  const _TopTabs(this.shell);

  final ChromeShell shell;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _Glass(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final tab in shell.tabs)
              Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: ShapeDecoration(
                  color: tab.id == shell.selected ? colors.fill : null,
                  shape: const StadiumBorder(),
                ),
                alignment: Alignment.center,
                child: tab.search
                    ? _Symbol(tab.symbol, size: 20, color: colors.text)
                    : Row(
                        spacing: 6,
                        children: [
                          Text(
                            tab.title,
                            textScaler: TextScaler.noScaling,
                            style: context.type.callout.copyWith(
                              fontWeight: FontWeight.w600,
                              color: tab.id == shell.selected
                                  ? colors.accent
                                  : colors.text,
                            ),
                          ),
                          if (tab.badge > 0)
                            SizedBox(
                              width: 18,
                              child: Transform.translate(
                                offset: const Offset(-15, 6),
                                child: _Badge(
                                  tab.badge,
                                  child: const SizedBox.square(dimension: 18),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar(this.shell, {required this.top});

  final ChromeShell shell;
  final double top;

  Widget _row(
    BuildContext context, {
    required String title,
    required String? symbol,
    required bool selected,
    bool action = false,
    int badge = 0,
  }) {
    final colors = context.colors;
    return Container(
      height: 44,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: ShapeDecoration(
        color: selected ? colors.fill : null,
        shape: const StadiumBorder(),
      ),
      child: Row(
        spacing: 12,
        children: [
          if (symbol != null)
            _Symbol(
              symbol,
              size: 21,
              color: selected || action ? colors.accent : colors.text,
            ),
          Expanded(
            child: Text(
              title,
              textScaler: TextScaler.noScaling,
              style: context.type.body.copyWith(
                color: selected ? colors.accent : colors.text,
              ),
            ),
          ),
          if (badge > 0)
            Text(
              '$badge',
              style: context.type.body.copyWith(color: colors.textSecondary),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _Glass(
    radius: 28,
    opacity: 0.8,
    child: Padding(
      padding: EdgeInsets.fromLTRB(10, top, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 44),
          if (shell.header case final header?)
            _row(
              context,
              title: header.title,
              symbol: header.symbol,
              selected: false,
              action: true,
            ),
          for (final tab in shell.tabs)
            _row(
              context,
              title: tab.title,
              symbol: tab.symbol,
              badge: tab.badge,
              selected: tab.id == shell.selected,
            ),
          const Spacer(),
          if (shell.footer case final footer?)
            _row(
              context,
              title: footer.title,
              symbol: footer.symbol,
              selected: false,
              action: true,
            ),
        ],
      ),
    ),
  );
}

class _Accessory extends StatelessWidget {
  const _Accessory(this.accessory);

  final ChromeAccessory accessory;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _Glass(
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 12,
            children: [
              if (accessory.symbol case final symbol?)
                _Symbol(symbol, size: 20, color: colors.accent),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      accessory.title,
                      maxLines: 1,
                      style: context.type.callout.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                    if (accessory.subtitle case final subtitle?)
                      Text(
                        subtitle,
                        maxLines: 1,
                        style: context.type.caption.copyWith(
                          color: colors.textSecondary,
                          height: 1.2,
                        ),
                      ),
                  ],
                ),
              ),
              if (accessory.action case final action?)
                _Symbol(action.symbol!, size: 18, color: colors.text),
            ],
          ),
        ),
      ),
    );
  }
}

class _Column extends StatelessWidget {
  const _Column(this.column, {required this.top, required this.inset});

  final ChromeColumn column;
  final double top;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final groups = <List<ChromeItem>>[];
    for (final item in column.items) {
      if (groups.isEmpty ||
          item.prominent ||
          groups.last.last.prominent ||
          // Words and symbols never share a piece of glass.
          (groups.last.last.symbol == null) != (item.symbol == null) ||
          groups.last.last.group != item.group) {
        groups.add([item]);
      } else {
        groups.last.add(item);
      }
    }
    return Stack(
      children: [
        PositionedDirectional(
          top: top,
          start: inset + FcSpace.x4,
          end: FcSpace.x4,
          height: 44,
          child: NavigationToolbar(
            middleSpacing: 10,
            leading: column.back != null
                ? const _Piece([
                    ChromeItem(
                      id: 'back',
                      title: '',
                      symbol: 'chevron.backward',
                    ),
                  ])
                : column.leading != null
                ? _Piece([column.leading!])
                : null,
            middle: column.titleVisible ? _Title(column) : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [for (final group in groups) _Piece(group)],
            ),
          ),
        ),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.column);

  final ChromeColumn column;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tappable = column.titleTappable || column.titleMenu.isNotEmpty;
    // Glass around a title says that it opens. Only a menu has an arrow as well.
    final arrow = column.art == null ? tappable : !column.titleTappable;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: column.art == null ? 4 : 8,
      children: [
        if (column.art case final art?) _orb(art),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: column.art == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Text(
                column.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: context.type.headline.copyWith(
                  fontSize: column.subtitle == null ? 17 : 15,
                  height: 1.2,
                ),
              ),
              if (column.subtitle case final subtitle?)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: context.type.caption.copyWith(
                    color: colors.textSecondary,
                    fontSize: 11.5,
                    height: 1.2,
                  ),
                ),
            ],
          ),
        ),
        if (tappable && arrow)
          _Symbol('chevron.down', size: 12, color: colors.textSecondary),
      ],
    );
    if (!tappable) return content;
    return _Glass(
      child: Container(
        height: 44,
        padding: EdgeInsetsDirectional.only(
          start: column.art == null ? 16 : 6,
          end: arrow && column.art != null ? 14 : 16,
        ),
        child: Center(widthFactor: 1, child: content),
      ),
    );
  }

  /// The real picture went to the platform. Its name says what is on it.
  static Widget _orb(String art) {
    final parts = art.split('-');
    AgentHue? hue;
    for (final each in AgentHue.values) {
      if (parts.contains(each.name)) hue = each;
    }
    return AgentOrb(
      hue: hue ?? AgentHue.graphite,
      size: 32,
      state: parts.contains(OrbState.needsYou.name)
          ? OrbState.needsYou
          : OrbState.idle,
      emoji: parts.length > 3 && parts[3].isNotEmpty ? parts[3] : null,
    );
  }
}

class _Piece extends StatelessWidget {
  const _Piece(this.items);

  final List<ChromeItem> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final prominent = items.first.prominent;
    return _Glass(
      tint: prominent ? colors.accent : null,
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in items)
              Container(
                constraints: const BoxConstraints(minWidth: 44),
                padding: EdgeInsets.symmetric(
                  horizontal: item.symbol == null ? 14 : 0,
                ),
                alignment: Alignment.center,
                child: item.symbol == null
                    ? Text(
                        item.title,
                        textScaler: TextScaler.noScaling,
                        style: context.type.headline.copyWith(
                          color: prominent ? colors.onAccent : colors.text,
                        ),
                      )
                    : _Badge(
                        item.badge,
                        child: _Symbol(
                          item.symbol!,
                          size: 21,
                          color: prominent
                              ? colors.onAccent
                              : item.enabled
                              ? colors.text
                              : colors.textTertiary,
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
