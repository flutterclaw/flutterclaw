import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'hero_text.dart';

/// The agents of this phone are starting, which is said only when it takes long.
class WakingView extends StatelessWidget {
  const WakingView({required this.isSlow, super.key});

  final bool isSlow;

  @override
  Widget build(BuildContext context) => isSlow
      ? WholeWords(
          context.words.welcomeWaking,
          textAlign: TextAlign.center,
          style: context.type.callout.copyWith(
            color: context.colors.textSecondary,
          ),
        )
      : const SizedBox.shrink();
}

/// Title and one or two sentences, the same on every page of the first start.
class WelcomeHeading extends StatelessWidget {
  const WelcomeHeading({required this.title, this.text, super.key});

  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          liveRegion: true,
          child: FcBalancedText(title, style: heroOf(context)),
        ),
        if (text case final text?)
          Padding(
            padding: const EdgeInsets.only(top: FcSpace.x3),
            child: FcBalancedText(
              text,
              style: type.body.copyWith(color: colors.textSecondary),
            ),
          ),
      ],
    );
  }
}

/// The agents of version 1 are here, or [isComplete] is false and something
/// needs the user.
class MovedHeading extends StatelessWidget {
  const MovedHeading({required this.isComplete, super.key});

  final bool isComplete;

  @override
  Widget build(BuildContext context) => WelcomeHeading(
    title: isComplete
        ? context.words.welcomeMoved
        : context.words.welcomeMovedMostly,
  );
}

/// The agents of version 1 are on their way.
class MovingInView extends StatelessWidget {
  const MovingInView(this.done, {super.key});

  final double done;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: words.welcomeMoving,
          text: words.welcomeMovingAbout,
        ),
        const SizedBox(height: FcSpace.x8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x8),
          child: FcProgress(value: done, label: words.welcomeMoving),
        ),
        const SizedBox(height: FcSpace.x4),
        WholeWords(
          words.percent(done),
          textAlign: TextAlign.center,
          style: context.type.callout.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: FcSpace.x8),
        WholeWords(
          words.welcomeMovingLeave,
          textAlign: TextAlign.center,
          style: context.type.footnote.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }
}

/// The agents of this phone cannot be used.
class CannotStartView extends StatelessWidget {
  const CannotStartView(this.reason, {super.key});

  final PhoneBroken reason;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: words.welcomeBroken,
          text: switch (reason) {
            PhoneBroken(isStorageFull: true, :final missingBytes?) =>
              words.welcomeBrokenFullBy(words.bytesToFree(missingBytes)),
            PhoneBroken(isStorageFull: true) => words.welcomeBrokenFull,
            _ => words.welcomeBrokenAbout,
          },
        ),
        // The sentence above says it all.
        if (reason.detail.isNotEmpty && !reason.isStorageFull) ...[
          const SizedBox(height: FcSpace.x5),
          FcWell(
            child: NaturalText(
              reason.detail,
              style: context.type.footnote.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// What can be done about it.
class CannotStartActions extends StatelessWidget {
  const CannotStartActions({
    required this.isBusy,
    required this.onRetry,
    required this.onOther,
    required this.onHelp,
    this.onWithoutOld,
    super.key,
  });

  final bool isBusy;
  final VoidCallback onRetry;
  final VoidCallback onOther;
  final VoidCallback onHelp;

  /// When only the data of version 1 is in the way.
  final VoidCallback? onWithoutOld;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FcButton(
          label: words.appTryAgain,
          size: FcButtonSize.large,
          expand: true,
          busy: isBusy,
          onPressed: onRetry,
        ),
        const SizedBox(height: FcSpace.x2),
        if (onWithoutOld case final onWithoutOld?)
          FcButton(
            label: words.phoneWithoutOld,
            kind: FcButtonKind.plain,
            onPressed: isBusy ? null : onWithoutOld,
          ),
        FcButton(
          label: words.welcomeBrokenOther,
          kind: FcButtonKind.plain,
          onPressed: onOther,
        ),
        FcButton(
          label: words.welcomeBrokenHelp,
          kind: FcButtonKind.plain,
          onPressed: onHelp,
        ),
      ],
    );
  }
}
