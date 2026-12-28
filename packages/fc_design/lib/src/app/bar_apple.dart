import 'package:flutter/widgets.dart';

import '../controls/feedback/indicators.dart';
import '../controls/overlays/menu.dart';
import '../controls/pressable.dart';
import '../foundation/direction.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import 'bar_item.dart';
import 'bar_title_text.dart';
import 'page.dart';
import 'strings.dart';

/// The navigation bar on iOS where the system does not draw it: opaque, with a
/// hairline once content is below it.
class AppleBar extends StatelessWidget {
  const AppleBar(this.parts, {super.key});

  final PageParts parts;

  static const double _height = 44;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final page = parts.page;
    final leading = parts.leading;
    final back = parts.back;
    final items = [...page.items, ?page.primaryAction];
    final fade = fc.motion.duration(FcMove.fade);
    return AnimatedContainer(
      duration: fade,
      decoration: BoxDecoration(
        color: parts.color,
        border: Border(
          bottom: BorderSide(
            color: parts.scrolledUnder
                ? fc.colors.line
                : fc.colors.line.withValues(alpha: 0),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: _height,
          child: MediaQuery.withClampedTextScaling(
            // Two lines of a title fill the bar sooner than one.
            maxScaleFactor: page.subtitle == null ? 1.3 : 1.15,
            child: NavigationToolbar(
              middleSpacing: FcSpace.x2,
              leading: leading != null
                  ? _padded(AppleBarButton(leading))
                  : back != null
                  ? _BackButton(back)
                  : const SizedBox(width: FcSpace.x4),
              middle: AnimatedOpacity(
                duration: fade,
                opacity: parts.titleGone ? 1 : 0,
                child: ExcludeSemantics(
                  excluding: !parts.titleGone,
                  child: ExcludeFocus(
                    excluding: !parts.titleGone,
                    child: IgnorePointer(
                      ignoring: !parts.titleGone,
                      child: AppleBarTitle(parts),
                    ),
                  ),
                ),
              ),
              trailing: _padded(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in items)
                      AppleBarButton(
                        item,
                        prominent: item == page.primaryAction,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _padded(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2),
    child: child,
  );
}

/// The title in a bar: name, what is below it, an orb before it.
class AppleBarTitle extends StatelessWidget {
  const AppleBarTitle(this.parts, {super.key});

  final PageParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final page = parts.page;
    final opens = page.onTitleTap != null || page.titleMenu.isNotEmpty;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (page.titleLeading case final leading?) ...[
          leading,
          const SizedBox(width: FcSpace.x2),
        ],
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: page.titleLeading == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: page.subtitle == null
                        ? BarTitleText(
                            page.title,
                            style: fc.type.headline,
                            lower: fc.type.footnote.copyWith(
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                            textAlign: TextAlign.center,
                          )
                        : NaturalText.label(
                            page.title,
                            maxLines: 1,
                            style: fc.type.callout.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                  if (opens)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 2),
                      // Down is a menu, sideways a page, as in Messages.
                      child: FcIconView(
                        page.onTitleTap == null ? FcIcon.down : FcIcon.next,
                        size: 13,
                        color: fc.colors.textTertiary,
                      ),
                    ),
                ],
              ),
              if (page.subtitle case final subtitle?)
                NaturalText.label(
                  subtitle,
                  maxLines: 1,
                  style: fc.type.caption.copyWith(
                    color: fc.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return TitleTap(
      page: page,
      builder: (context, onTap) => Semantics(
        header: true,
        button: onTap != null,
        onTap: onTap,
        child: Pressable(
          onTap: onTap,
          builder: (context, state) => FocusRing(
            visible: state.focused,
            radius: fc.shape.well,
            child: Opacity(
              opacity: state.pressed ? 0.5 : 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: onTap == null ? 0 : fc.target,
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives the title of a page what a tap on it does.
class TitleTap extends StatelessWidget {
  const TitleTap({required this.page, required this.builder, super.key});

  final FcPage page;
  final Widget Function(BuildContext context, VoidCallback? onTap) builder;

  @override
  Widget build(BuildContext context) =>
      page.onTitleTap != null || page.titleMenu.isEmpty
      ? builder(context, page.onTitleTap)
      : FcMenu(actions: page.titleMenu, builder: builder);
}

/// The title in the content of the first page of a destination.
class AppleLargeTitle extends StatelessWidget {
  const AppleLargeTitle(this.parts, {super.key});

  final PageParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final page = parts.page;
    final margin = parts.marginOf(context);
    final subtitle = page.subtitle;
    final opens = page.onTitleTap != null || page.titleMenu.isNotEmpty;
    final arrow = Padding(
      padding: const EdgeInsetsDirectional.only(start: FcSpace.x1),
      child: FcIconView(
        FcIcon.down,
        size: subtitle == null ? 18 : 13,
        color: subtitle == null ? fc.colors.textSecondary : fc.colors.accent,
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x1, margin, FcSpace.x2),
      child: ExcludeSemantics(
        // The bar says it then.
        excluding: parts.titleGone,
        child: Row(
          children: [
            if (page.titleLeading case final leading?) ...[
              leading,
              const SizedBox(width: FcSpace.x3),
            ],
            Expanded(
              child: TitleTap(
                page: page,
                builder: (context, onTap) => Semantics(
                  header: true,
                  button: onTap != null,
                  onTap: onTap,
                  child: Pressable(
                    onTap: onTap,
                    builder: (context, state) => FocusRing(
                      visible: state.focused,
                      radius: fc.shape.well,
                      child: Opacity(
                        opacity: state.pressed ? 0.5 : 1,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                children: [
                                  wholeWordsIn(
                                    context,
                                    fc.type.largeTitle,
                                    page.title,
                                  ),
                                  if (opens && subtitle == null)
                                    WidgetSpan(
                                      alignment: PlaceholderAlignment.middle,
                                      child: arrow,
                                    ),
                                ],
                              ),
                              style: fc.type.largeTitle,
                            ),
                            if (subtitle != null)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    wholeWordsIn(
                                      context,
                                      fc.type.callout,
                                      subtitle,
                                    ),
                                    if (opens)
                                      WidgetSpan(
                                        alignment: PlaceholderAlignment.middle,
                                        child: arrow,
                                      ),
                                  ],
                                ),
                                style: fc.type.callout.copyWith(
                                  color: opens
                                      ? fc.colors.accent
                                      : fc.colors.textSecondary,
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
          ],
        ),
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton(this.onTap);

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AppleBarTarget(
    label: context.strings.back,
    onTap: onTap,
    child: FcIconView(FcIcon.back, size: 26, color: context.colors.accent),
  );
}

/// A symbol or a word in the bar.
class AppleBarButton extends StatelessWidget {
  const AppleBarButton(this.item, {this.prominent = false, super.key});

  final FcBarItem item;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final filled = prominent || item.prominent;
    final ink = !item.enabled
        ? colors.textTertiary
        : filled
        ? colors.onAccent
        : colors.accent;
    Widget content = item.showLabel
        ? WholeWords(
            item.label,
            maxLines: 1,
            style: fc.type.body.copyWith(
              color: ink,
              fontWeight: filled ? FontWeight.w600 : null,
            ),
          )
        : FcIconView(item.icon, size: filled ? 18 : 23, color: ink);
    if (filled || item.selected) {
      content = Container(
        height: 32,
        constraints: const BoxConstraints(minWidth: 32),
        padding: EdgeInsets.symmetric(
          horizontal: item.showLabel ? FcSpace.x3 : 0,
        ),
        decoration: ShapeDecoration(
          color: !item.enabled
              ? colors.fill
              : filled
              ? colors.accent
              : colors.accentContainer,
          shape: const StadiumBorder(),
        ),
        child: Center(widthFactor: 1, child: content),
      );
    }
    if (item.badge > 0) {
      content = Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          PositionedDirectional(
            end: -8,
            top: -7,
            child: MediaQuery.withNoTextScaling(
              child: FcBadge(count: item.badge),
            ),
          ),
        ],
      );
    }
    Widget target(VoidCallback? onTap, [VoidCallback? onLongPress]) =>
        AppleBarTarget(
          label: item.label,
          value: item.badge > 0 ? '${item.badge}' : null,
          selected: item.selected,
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        );
    return item.menu.isEmpty
        ? target(item.onPressed)
        : FcMenu(
            actions: item.menu,
            builder: (context, open) => target(
              item.onPressed ?? open,
              item.onPressed == null ? null : open,
            ),
          );
  }
}

/// The area that takes the taps for something small in a bar.
class AppleBarTarget extends StatelessWidget {
  const AppleBarTarget({
    required this.label,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.value,
    this.selected = false,
    super.key,
  });

  final String label;
  final String? value;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: onTap != null,
    selected: selected ? true : null,
    label: label,
    value: value,
    onTap: onTap,
    onLongPress: onLongPress,
    excludeSemantics: true,
    child: Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      builder: (context, state) => FocusRing(
        visible: state.focused,
        radius: context.fc.shape.well,
        child: Opacity(
          opacity: state.pressed ? 0.4 : 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(widthFactor: 1, heightFactor: 1, child: child),
            ),
          ),
        ),
      ),
    ),
  );
}
