import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/feedback/surfaces.dart';
import '../../controls/overlays/menu_region.dart';
import '../../controls/pressable.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'attachment.dart';
import 'sound.dart';
import 'sound_line.dart';

/// Where a recording stands.
enum FcVoicePlace {
  /// The user has sent it: in the color of their messages.
  said,

  /// An agent has made it: a card like that of a file.
  made,

  /// Waits in the composer.
  waiting,
}

/// A recording that plays where it is: a button, the line on which the place moves,
/// the time that has passed and the rest, and the speed.
///
/// The line has no waves: nobody knows how loud it is before it was decoded, and
/// invented ones would tell something that is not true.
class FcVoiceMessage extends StatelessWidget {
  const FcVoiceMessage({
    required this.attachment,
    required this.sound,
    this.place = FcVoicePlace.made,
    this.actions = const [],
    this.onRemove,
    super.key,
  });

  final FcAttachment attachment;
  final FcSound sound;
  final FcVoicePlace place;

  /// Share, save and what else can be done with it.
  final List<FcAction> actions;

  /// Takes it out of the composer.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final isSaid = place == FcVoicePlace.said;
    final failure = attachment.failure;
    final danger = fc.colors.tone(FcTone.danger);
    final ink = isSaid ? tint.onContainer : fc.colors.textSecondary;
    // Digits and buttons in the color of the bubble.
    final quiet = isSaid
        ? HueColors(
            solid: tint.onContainer,
            onSolid: tint.container,
            container: tint.container,
            onContainer: tint.onContainer,
            orb: tint.orb,
          )
        : quietTint(fc.colors);
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final buttons = [
      if (failure == null) _Speed(sound: sound, tint: quiet),
      if (actions.isNotEmpty)
        FcIconButton(
          icon: FcIcon.more,
          label: context.strings.more,
          tint: quiet,
          onPressed: null,
          menu: actions,
        ),
      if (onRemove case final onRemove?)
        FcIconButton(
          icon: FcIcon.close,
          label: '${context.strings.remove}, ${attachment.name}',
          tint: quiet,
          onPressed: onRemove,
        ),
    ];
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x1,
        vertical: FcSpace.x1,
      ),
      // Time runs from left to right for players in every language.
      child: Row(
        textDirection: TextDirection.ltr,
        children: [
          _Play(
            attachment: attachment,
            sound: sound,
            isEnabled: failure == null,
          ),
          const SizedBox(width: FcSpace.x1),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: WholeWords(
                    failure ?? attachment.name,
                    maxLines: linesFor(context, failure == null ? 1 : 3),
                    style: fc.type.footnote.copyWith(
                      color: failure == null ? ink : danger.ink,
                    ),
                  ),
                ),
                SoundLine(
                  sound: sound,
                  name: attachment.name,
                  detail: attachment.detail,
                  ink: ink,
                  active: tint.solid,
                ),
              ],
            ),
          ),
          // One below the other where the line would have no room.
          if (large && buttons.length > 1)
            Column(mainAxisSize: MainAxisSize.min, children: buttons)
          else
            ...buttons,
        ],
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: large ? 420 : 340),
      child: switch (place) {
        // A screen reader finds the same behind the button at the end.
        FcVoicePlace.made => MenuRegion(
          actions: actions,
          builder: (context, _) =>
              FcCard(padding: EdgeInsets.zero, child: content),
        ),
        FcVoicePlace.said || FcVoicePlace.waiting => DecoratedBox(
          decoration: ShapeDecoration(
            color: isSaid ? tint.container : fc.colors.fill,
            shape: fc.shape.rounded(
              isSaid
                  ? fc.shape.bubble
                  : FcShape.inner(fc.shape.composer, FcSpace.x2),
              side: failure != null
                  ? BorderSide(color: danger.ink)
                  : isSaid && fc.colors.highContrast
                  ? BorderSide(color: tint.solid)
                  : BorderSide.none,
            ),
          ),
          child: content,
        ),
      },
    );
  }
}

class _Play extends StatelessWidget {
  const _Play({
    required this.attachment,
    required this.sound,
    required this.isEnabled,
  });

  final FcAttachment attachment;
  final FcSound sound;
  final bool isEnabled;

  static const double _circle = 40;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final tint = isEnabled ? AgentTint.of(context) : quietTint(context.colors);
    return ListenableBuilder(
      listenable: sound,
      builder: (context, _) {
        final state = sound.state;
        final isStill = state == FcSoundState.still;
        final onTap = !isEnabled
            ? null
            : isStill
            ? sound.play
            : sound.pause;
        return Semantics(
          container: true,
          button: true,
          enabled: isEnabled,
          label: '${isStill ? words.play : words.pause}, ${attachment.name}',
          onTap: onTap,
          excludeSemantics: true,
          child: Pressable(
            onTap: onTap,
            builder: (context, press) => SizedBox.square(
              dimension: context.fc.target,
              child: Center(
                child: FocusRing(
                  visible: press.focused,
                  radius: _circle / 2,
                  child: Container(
                    width: _circle,
                    height: _circle,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tint.solid.withValues(
                        alpha: press.pressed ? 0.8 : 1,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: state == FcSoundState.loading
                        ? FcSpinner(size: 18, color: tint.onSolid)
                        : FcIconView(
                            isStill ? FcIcon.play : FcIcon.pause,
                            size: 20,
                            color: tint.onSolid,
                          ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// "1.5×". A tap goes on to the next speed.
class _Speed extends StatelessWidget {
  const _Speed({required this.sound, required this.tint});

  final FcSound sound;
  final HueColors tint;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.chatStrings;
    return ListenableBuilder(
      listenable: sound,
      builder: (context, _) => Semantics(
        container: true,
        button: true,
        label: words.speed,
        value: words.speedOf(sound.speed),
        onTap: sound.turnSpeed,
        excludeSemantics: true,
        child: Pressable(
          onTap: sound.turnSpeed,
          builder: (context, press) => ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: fc.target,
              minHeight: fc.target,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: FocusRing(
                visible: press.focused,
                radius: FcSpace.x2,
                child: WholeWords(
                  words.speedOf(sound.speed),
                  textDirection: TextDirection.ltr,
                  style: fc.type.footnote.copyWith(
                    color: tint.solid.withValues(
                      alpha: press.pressed ? 0.6 : 1,
                    ),
                    fontWeight: fc.type.button.fontWeight,
                    fontFeatures: const [FontFeature.tabularFigures()],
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
