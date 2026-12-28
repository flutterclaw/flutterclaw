import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../../app/bar_item.dart';
import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../button.dart';
import '../ground.dart';
import '../tappable.dart';
import 'sheet_extent.dart';

/// The surface of a sheet with its handle, title and buttons. The whole of it can
/// be dragged where the content does not scroll.
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    required this.extent,
    required this.title,
    required this.items,
    required this.scrolls,
    required this.floats,
    required this.onClose,
    required this.child,
    super.key,
  });

  final SheetExtent extent;
  final String? title;
  final List<FcBarItem> items;
  final bool scrolls;

  /// Keeps a distance to the edge even at full height.
  final bool floats;

  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final apple = fc.isApple;
    final elevated = fc.copyWith(colors: fc.colors.lifted);
    // Fields of Material look for one.
    final content = apple
        ? child
        : Material(type: MaterialType.transparency, child: child);
    final header = title == null && items.isEmpty
        ? null
        : _Header(title: title, items: items, onClose: onClose);
    final isHuge = hasHugeText(context);
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onVerticalDragStart: (_) => extent.hold(),
      onVerticalDragUpdate: (details) => extent.dragBy(-details.primaryDelta!),
      onVerticalDragEnd: (details) =>
          extent.release(-(details.primaryVelocity ?? 0)),
      onVerticalDragCancel: () => extent.release(0),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: fc.target,
            child: _HandleReach(extent),
          ),
          LayoutBuilder(
            builder: (context, room) => Column(
              mainAxisSize: scrolls ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Handle(extent),
                if (header != null)
                  // Above a keyboard the largest title would leave nothing for
                  // the field.
                  isHuge
                      ? ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: room.maxHeight / 2,
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            child: header,
                          ),
                        )
                      : header,
                if (scrolls)
                  Expanded(child: content)
                else
                  Flexible(child: content),
              ],
            ),
          ),
        ],
      ),
    );
    return FcTheme(
      data: elevated,
      child: OnGroups(
        isOn: true,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: elevated.colors.text),
          child: AnimatedBuilder(
            animation: extent.height,
            builder: (context, body) {
              // iOS lets a sheet float until it is fully open.
              final inset = apple
                  ? FcSpace.x2 * (floats ? 1 : 1 - extent.openness)
                  : 0.0;
              final radius = Radius.circular(fc.shape.sheet);
              final bottom = apple
                  ? Radius.circular(
                      fc.shape.sheet * (floats ? 1 : 1 - extent.openness),
                    )
                  : Radius.zero;
              final corners = BorderRadius.vertical(
                top: radius,
                bottom: bottom,
              );
              final side = fc.colors.highContrast
                  ? hairline(context)
                  : BorderSide.none;
              final shape = apple
                  ? RoundedSuperellipseBorder(borderRadius: corners, side: side)
                  : RoundedRectangleBorder(borderRadius: corners, side: side);
              return Padding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, inset),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: FcSpace.form),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: elevated.colors.groupedPage,
                      shape: shape,
                    ),
                    child: ClipPath(
                      clipper: ShapeBorderClipper(shape: shape),
                      child: body,
                    ),
                  ),
                ),
              );
            },
            child: body,
          ),
        ),
      ),
    );
  }
}

class _Handle extends StatelessWidget {
  const _Handle(this.extent);

  final SheetExtent extent;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final apple = fc.isApple;
    final handle = Padding(
      padding: EdgeInsets.only(
        top: apple ? 5 : FcSpace.x4,
        bottom: apple ? FcSpace.x2 : FcSpace.x4,
      ),
      child: Center(
        heightFactor: 1,
        child: Container(
          width: apple ? 36 : 32,
          height: apple ? 5 : 4,
          decoration: ShapeDecoration(
            color: fc.colors.textSecondary.withValues(alpha: apple ? 0.5 : 0.7),
            shape: const StadiumBorder(),
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: extent.height,
      builder: (context, child) => extent.isResizable
          ? IgnorePointer(child: child)
          // On iOS the handle is only there if it can do something.
          : apple
          ? const SizedBox(height: FcSpace.x3)
          : child!,
      child: handle,
    );
  }
}

/// Takes a tap in place of the small handle. It lies below the title and the
/// buttons, which keep their own.
class _HandleReach extends StatelessWidget {
  const _HandleReach(this.extent);

  final SheetExtent extent;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: extent.height,
    builder: (context, _) => extent.isResizable
        ? Semantics(
            container: true,
            button: true,
            label: context.strings.resizeSheet,
            expanded: extent.isAtMax,
            onTap: extent.toggle,
            onTapHint: extent.isAtMax
                ? context.strings.collapse
                : context.strings.expand,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: extent.toggle,
            ),
          )
        : const SizedBox.shrink(),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.items,
    required this.onClose,
  });

  final String? title;
  final List<FcBarItem> items;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final apple = fc.isApple;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final text = title == null
        ? const SizedBox.shrink()
        : Semantics(
            header: true,
            child: WholeWords(
              title!,
              maxLines: linesFor(context, 2),
              textAlign: apple && !large ? TextAlign.center : TextAlign.start,
              style: (apple ? fc.type.headline : fc.type.heading).copyWith(
                color: fc.colors.text,
              ),
            ),
          );
    final buttons = [for (final item in items) SheetItem(item)];
    if (!apple || large) {
      final all = [...buttons, if (apple) _Close(onClose)];
      // A long word of the title needs the whole width.
      final stacked = all.isNotEmpty && hasHugeText(context);
      return Padding(
        padding: EdgeInsetsDirectional.only(
          // Above the edge of the groups and of plain text, like on a page.
          start: apple ? FcSpace.x5 : FcWidth.of(context).margin,
          end: FcSpace.x3,
          bottom: FcSpace.x2,
        ),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: apple ? FcSpace.x2 : 0,
                    children: all,
                  ),
                  text,
                ],
              )
            : Row(
                spacing: apple ? FcSpace.x2 : 0,
                children: [
                  Expanded(child: text),
                  ...all,
                ],
              ),
      );
    }
    // The title is in the middle of the sheet, not of what the buttons leave.
    return Padding(
      padding: const EdgeInsets.only(
        left: FcSpace.x3,
        right: FcSpace.x3,
        bottom: FcSpace.x2,
      ),
      child: SizedBox(
        height: 44,
        child: NavigationToolbar(
          leading: _Close(onClose),
          middle: text,
          trailing: buttons.isEmpty
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: FcSpace.x2,
                  children: buttons,
                ),
          middleSpacing: FcSpace.x2,
        ),
      ),
    );
  }
}

class _Close extends StatelessWidget {
  const _Close(this.onClose);

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => _AppleItem(
    icon: FcIcon.close,
    label: context.strings.close,
    onTap: onClose,
  );
}

/// A bar item where there is no bar.
class SheetItem extends StatelessWidget {
  const SheetItem(this.item, {super.key});

  final FcBarItem item;

  @override
  Widget build(BuildContext context) {
    final kind = item.prominent ? FcButtonKind.primary : FcButtonKind.plain;
    if (item.showLabel) {
      return FcButton(label: item.label, kind: kind, onPressed: item.onPressed);
    }
    if (context.fc.isApple && !item.prominent && item.menu.isEmpty) {
      return _AppleItem(
        icon: item.icon,
        label: item.label,
        selected: item.selected,
        onTap: item.onPressed,
      );
    }
    return FcIconButton(
      icon: item.icon,
      label: item.label,
      kind: kind,
      selected: item.selected,
      menu: item.menu,
      onPressed: item.onPressed,
    );
  }
}

/// The round button in the corner of a sheet of iOS. Neutral: only the one that
/// finishes the task has a color.
class _AppleItem extends StatelessWidget {
  const _AppleItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final FcIcon icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final size = symbolSize(context, fc.target);
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      selected: selected ? true : null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: TappableSurface(
        color: selected ? fc.colors.accentContainer : fc.colors.fill,
        radius: size / 2,
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: FcIconView(
              icon,
              size: symbolSize(context, 18),
              color: onTap == null
                  ? fc.colors.textTertiary
                  : selected
                  ? fc.colors.onAccentContainer
                  : fc.colors.text,
            ),
          ),
        ),
      ),
    );
  }
}
