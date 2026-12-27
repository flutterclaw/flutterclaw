import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'announce.dart';
import 'mark.dart';

/// The mark of who is being connected, what this step does, and a line about
/// them.
class StepHeader extends StatelessWidget {
  const StepHeader({
    required this.title,
    required this.name,
    this.providerId,
    this.text,
    this.art,
    super.key,
  });

  final String title;
  final String name;
  final String? providerId;
  final String? text;

  /// In place of the mark.
  final Widget? art;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final margin = FcWidth.of(context).margin;
    const size = FcSpace.x12 + FcSpace.x6;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: Column(
            children: [
              art ??
                  (providerId == null
                      ? Mark.letter(name: name, size: size)
                      : Mark.provider(providerId!, name: name, size: size)),
              const SizedBox(height: FcSpace.x4),
              Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: type.title.copyWith(color: colors.text),
                ),
              ),
              if (text case final text?) ...[
                const SizedBox(height: FcSpace.x1),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: type.callout.copyWith(color: colors.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What is docked at the bottom of a step, as wide as a form.
class BottomAction extends StatefulWidget {
  const BottomAction({required this.child, this.trouble, super.key});

  final Widget child;

  /// Why the action did not work, above it. Announced when it appears.
  final String? trouble;

  @override
  State<BottomAction> createState() => _BottomActionState();
}

class _BottomActionState extends State<BottomAction> {
  @override
  void didUpdateWidget(BottomAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trouble = widget.trouble;
    if (trouble != null && trouble != oldWidget.trouble) {
      announceOnApple(context, trouble);
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = context.colors.groupedPage;
    final margin = FcWidth.of(context).margin;
    // Behind it, so that text scrolled under a button that is off does not
    // shine through.
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [page.withValues(alpha: 0), page, page],
          stops: const [0, 0.2, 1],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, FcSpace.x3),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: FcSpace.form),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.trouble case final trouble?) ...[
                  // With huge text it would cover the field it is about.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight:
                          (MediaQuery.sizeOf(context).height -
                              MediaQuery.viewInsetsOf(context).bottom) *
                          0.4,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: FcBanner(tone: FcTone.danger, text: trouble),
                    ),
                  ),
                  const SizedBox(height: FcSpace.x2),
                ],
                widget.child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
