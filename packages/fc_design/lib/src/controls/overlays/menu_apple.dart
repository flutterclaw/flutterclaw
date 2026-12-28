import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../pressable.dart';
import '../tappable.dart';
import 'menu_panel.dart';
import 'overlay.dart';

/// The menu of iOS 26: symbols in front of the text, a line between sections.
class AppleMenu extends StatelessWidget {
  const AppleMenu({required this.sections, required this.back, super.key});

  final List<List<MenuEntry>> sections;
  final MenuEntry? back;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final all = [for (final section in sections) ...section];
    // Texts line up whether or not their own entry has a mark or a symbol.
    final marks = all.any((entry) => entry.action.selected);
    // In the largest letters a word needs the place of its symbol as well.
    final isHuge = hasHugeText(context);
    final icons = !isHuge && all.any((entry) => entry.action.icon != null);
    return ConstrainedBox(
      constraints: BoxConstraints.tightFor(
        width: isHuge
            ? 420
            : large
            ? 330
            : 250,
      ),
      child: ApplePanel(
        radius: 32,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (back case final back?) ...[_AppleBack(back), const _Line()],
              for (final (i, section) in sections.indexed) ...[
                if (i > 0) const _Line(),
                for (final entry in section)
                  _AppleEntry(entry, marks: marks, icons: icons),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 21,
    child: Center(
      child: Container(
        height: hairline(context).width,
        margin: const EdgeInsets.symmetric(horizontal: FcSpace.x5),
        color: context.colors.line,
      ),
    ),
  );
}

class _AppleRow extends StatelessWidget {
  const _AppleRow({required this.entry, required this.child});

  final MenuEntry entry;
  final Widget child;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: entry.onTap,
    focusNode: entry.focus,
    builder: (context, state) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: state.pressed || state.focused || state.hovered
                ? context.colors.pressed
                : context.colors.pressed.withValues(alpha: 0),
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FcSpace.x3,
              vertical: FcSpace.x2,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _AppleBack extends StatelessWidget {
  const _AppleBack(this.entry);

  final MenuEntry entry;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Semantics(
      container: true,
      button: true,
      label: entry.action.label,
      hint: context.strings.back,
      onTap: entry.onTap,
      excludeSemantics: true,
      child: _AppleRow(
        entry: entry,
        child: Row(
          spacing: FcSpace.x2,
          children: [
            FcIconView(
              FcIcon.back,
              size: symbolSize(context, 17),
              color: fc.colors.textSecondary,
            ),
            Expanded(
              child: WholeWords(
                entry.action.label,
                style: fc.type.body.copyWith(
                  color: fc.colors.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppleEntry extends StatelessWidget {
  const _AppleEntry(this.entry, {required this.marks, required this.icons});

  final MenuEntry entry;
  final bool marks;
  final bool icons;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final action = entry.action;
    final ink = !action.enabled
        ? fc.colors.textTertiary
        : action.destructive
        ? fc.colors.tone(FcTone.danger).ink
        : fc.colors.text;
    double symbol(double size) => hasHugeText(context)
        ? symbolSize(context, size)
        : MediaQuery.textScalerOf(context).scale(size);
    return Semantics(
      container: true,
      button: true,
      enabled: action.enabled,
      selected: action.selected ? true : null,
      label: action.label,
      value: action.subtitle,
      onTap: entry.onTap,
      excludeSemantics: true,
      child: _AppleRow(
        entry: entry,
        child: Row(
          children: [
            if (marks)
              SizedBox(
                width: symbol(17) + FcSpace.x1,
                child: action.selected
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FcIconView(
                          FcIcon.check,
                          size: symbol(15),
                          color: ink,
                        ),
                      )
                    : null,
              ),
            if (icons)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: FcSpace.x3),
                child: SizedBox(
                  width: symbol(20),
                  child: action.icon == null
                      ? null
                      : FcIconView(action.icon!, size: symbol(19), color: ink),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  WholeWords(
                    action.label,
                    style: fc.type.body.copyWith(color: ink),
                  ),
                  if (action.subtitle case final subtitle?)
                    WholeWords(
                      subtitle,
                      style: fc.type.footnote.copyWith(
                        color: action.enabled
                            ? fc.colors.textSecondary
                            : fc.colors.textTertiary,
                      ),
                    ),
                ],
              ),
            ),
            if (action.children.isNotEmpty)
              FcIconView(
                FcIcon.next,
                size: symbol(13),
                color: fc.colors.textTertiary,
              ),
          ],
        ),
      ),
    );
  }
}
