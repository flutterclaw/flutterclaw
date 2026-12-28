import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../controls/balanced_text.dart';
import '../../controls/identity/agent_orb.dart';
import '../../controls/identity/orb_light.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
import '../../foundation/type.dart';
import '../../foundation/whole_words.dart';
import '../../material/motion.dart';
import '../quiet.dart';
import 'suggestions.dart';

/// A chat before its first message: the agent, a greeting, and up to four things it can
/// do. For `FcTranscript.empty`.
class FcChatEmpty extends StatelessWidget {
  const FcChatEmpty({
    required this.greeting,
    this.detail,
    this.onDetail,
    this.suggestions = const [],
    this.emoji,
    this.image,
    this.state = OrbState.idle,
    super.key,
  });

  /// "Good morning, Ana".
  final String greeting;

  /// "Vera runs on Studio Mac".
  final String? detail;

  /// Changes what [detail] tells. An arrow then follows it.
  final VoidCallback? onDetail;
  final List<FcSuggestion> suggestions;

  /// Of the agent, on its orb.
  final String? emoji;
  final ImageProvider? image;
  final OrbState state;

  /// The space in which everything is as large as it should be, and the one in
  /// which the orb is as small as it gets, as with the keyboard on a small phone.
  /// In between it follows the keyboard, or it would jump on the way.
  static const double _high = 520;
  static const double _low = 240;

  static const double _widest = 560;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final hue =
        context.dependOnInheritedWidgetOfExactType<AgentTint>()?.hue ??
        AgentHue.wing;
    final covered = MediaQuery.paddingOf(context);
    final margins =
        covered + EdgeInsets.symmetric(horizontal: FcWidth.of(context).margin);
    // The one large gesture of the app. It is large already, so that it need not
    // grow as far as the rest.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    final FcType(:title, :hero) = fc.isApple
        ? FcType.apple(scale: scaler.scale(10) / 10)
        : fc.type;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight - covered.vertical;
        final room = ((height - _low) / (_high - _low)).clamp(0.0, 1.0);
        double fit(double least, double most) => least + (most - least) * room;
        final line = math.min(
          _widest,
          constraints.maxWidth - margins.horizontal,
        );
        // A long word would break in the middle.
        final fits = greeting
            .split(' ')
            .every(
              (word) =>
                  widthOfText(context, word, hero, textScaler: scaler) <= line,
            );
        final style = fits ? TextStyle.lerp(title, hero, room)! : title;
        return SingleChildScrollView(
          padding: margins,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: height.isFinite && height > 0 ? height : 0,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _widest),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: FcSpace.x4),
                    Center(
                      child: FcOrbLight(
                        hue: hue,
                        reach: fit(140, 300),
                        child: SpringBuilder(
                          from: fc.motion.reduced ? null : 0.6,
                          value: 1,
                          move: FcMove.large,
                          builder: (context, scale, child) =>
                              Transform.scale(scale: scale, child: child),
                          child: AgentOrb(
                            hue: hue,
                            size: fit(40, 112),
                            emoji: emoji,
                            image: image,
                            state: state,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: fit(FcSpace.x3, FcSpace.x6)),
                    Semantics(
                      header: true,
                      child: WholeWords(
                        greeting,
                        textAlign: TextAlign.center,
                        textScaler: scaler,
                        style: style.copyWith(color: fc.colors.text),
                      ),
                    ),
                    if (detail case final detail?)
                      if (onDetail case final onDetail?)
                        Center(child: _Choice(detail, onTap: onDetail))
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: FcSpace.x1),
                          child: FcBalancedText(
                            detail,
                            style: fc.type.callout.copyWith(
                              color: fc.colors.textSecondary,
                            ),
                          ),
                        ),
                    if (suggestions.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(
                          top: fit(FcSpace.x4, FcSpace.x8),
                        ),
                        child: FcSuggestions(suggestions: suggestions),
                      ),
                    const SizedBox(height: FcSpace.x4),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The line below the greeting when it can be changed.
class _Choice extends StatelessWidget {
  const _Choice(this.text, {required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return MergeSemantics(
      child: Semantics(
        button: true,
        onTap: onTap,
        child: TappableSurface(
          color: colors.raised.withValues(alpha: 0),
          radius: fc.target / 2,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: fc.target),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: FcSpace.x1,
                children: [
                  Flexible(
                    // The name of a model ends with a number, which would stand
                    // alone in the last line.
                    child: FcBalancedText(
                      text,
                      style: fc.type.callout.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  FcIconView(
                    FcIcon.down,
                    size: arrowSize(context, material: 16),
                    color: colors.textTertiary,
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
