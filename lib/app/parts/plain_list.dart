import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// A header above rows that stand on the page itself.
class PlainHeader extends StatelessWidget {
  const PlainHeader(
    this.text, {
    this.trailing,
    this.semanticLabel,
    this.isLive = false,
    super.key,
  });

  final String text;
  final Widget? trailing;

  /// In place of [text], for screen readers.
  final String? semanticLabel;

  /// Whether TalkBack reads it by itself when it changes.
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final title = Semantics(
      container: true,
      header: true,
      liveRegion: isLive,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: WholeWords(
        text,
        style: (fc.isApple ? fc.type.headline : fc.type.button).copyWith(
          color: fc.isApple ? fc.colors.textSecondary : fc.colors.accent,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        FcSpace.x4,
        FcSpace.x5,
        // The words of a button begin and end within its own space.
        trailing == null
            ? FcSpace.x4
            : context.fc.isApple
            ? FcSpace.x2
            : FcSpace.x1,
        FcSpace.x1,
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
              children: [
                Expanded(child: title),
                ?trailing,
              ],
            ),
    );
  }
}

/// Below what is there: what is missing, and a button that gets it.
class ListEnd extends StatelessWidget {
  const ListEnd(
    this.text, {
    required this.action,
    required this.onPressed,
    super.key,
  });

  final String? text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(FcSpace.x4),
    child: Column(
      children: [
        if (text case final text?)
          WholeWords(
            text,
            textAlign: TextAlign.center,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        FcButton(
          label: action,
          kind: FcButtonKind.plain,
          size: FcButtonSize.small,
          onPressed: onPressed,
        ),
      ],
    ),
  );
}
