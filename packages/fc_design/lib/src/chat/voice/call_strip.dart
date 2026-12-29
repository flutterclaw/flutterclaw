import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../controls/identity/agent_orb.dart';
import '../../controls/one_line.dart';
import '../../controls/pressable.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'voice_view.dart';

/// A spoken conversation that goes on while the user looks at something else: the
/// small form of an `FcVoiceView`, for an `FcTopStrip`.
class FcCallStrip extends StatelessWidget {
  const FcCallStrip({
    required this.state,
    required this.title,
    required this.label,
    required this.onOpen,
    required this.onEnd,
    this.status,
    this.needsYou = false,
    this.level,
    this.muted = false,
    this.onMute,
    this.onResume,
    this.emoji,
    super.key,
  });

  final FcVoiceState state;

  /// Who the user talks with.
  final String title;

  /// The same in a sentence, for screen readers.
  final String label;

  /// In place of the usual word for [state], as in `FcVoiceView`.
  final String? status;

  /// It waits for an answer that only the user can give, on the page.
  final bool needsYou;

  /// Loudness from 0 to 1 of whoever speaks now.
  final ValueListenable<double>? level;

  final bool muted;
  final ValueChanged<bool>? onMute;

  /// In place of [onMute] while nobody listens or speaks.
  final VoidCallback? onResume;

  /// Shows it in large.
  final VoidCallback onOpen;
  final VoidCallback onEnd;

  /// Of the agent, on its orb.
  final String? emoji;

  static const double _orb = 32;
  static const double _least = 56;
  static const double _outside = FcSpace.x1;

  /// How much room it takes. Every text in it has one line.
  static double heightOf(BuildContext context) {
    final type = context.type;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) =>
        scaler.scale(style.fontSize!) * (style.height ?? 1.4);
    final words =
        line(type.footnote) + (hasHugeText(context) ? 0 : line(type.callout));
    return (math.max(_least, words + FcSpace.x3) + 2 * _outside).ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final words = context.chatStrings;
    final tint = AgentTint.of(context);
    final waits = colors.tone(FcTone.needsYou);
    final (ground, ink) = needsYou
        ? (waits.container, waits.onContainer)
        : fc.isApple
        ? (colors.raised, colors.text)
        : (tint.container, tint.onContainer);
    final shape = fc.isApple ? fc.shape.field : fc.shape.card;
    return SizedBox(
      height: heightOf(context),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FcSpace.x2,
              vertical: _outside,
            ),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: ground,
                shape: fc.shape.rounded(
                  shape,
                  side: fc.isApple
                      ? BorderSide(color: colors.line, width: 0.5)
                      : BorderSide.none,
                ),
                shadows: [
                  if (fc.isApple)
                    BoxShadow(
                      color: colors.shadow,
                      blurRadius: FcSpace.x4,
                      offset: const Offset(0, FcSpace.x1),
                    ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(child: _opener(context, ink, shape)),
                  if (onResume case final onResume?)
                    _Round(
                      icon: FcIcon.play,
                      label: words.resume,
                      ground: colors.fill,
                      ink: ink,
                      onPressed: onResume,
                    )
                  else if (onMute case final onMute?)
                    _Round(
                      icon: muted ? FcIcon.micOff : FcIcon.mic,
                      label: muted ? words.unmute : words.mute,
                      ground: muted ? ink : colors.fill,
                      ink: muted ? ground : ink,
                      onPressed: () => onMute(!muted),
                    ),
                  _Round(
                    icon: FcIcon.endCall,
                    label: words.end,
                    ground: colors.tone(FcTone.danger).solid,
                    ink: colors.tone(FcTone.danger).onSolid,
                    onPressed: onEnd,
                  ),
                  const SizedBox(width: FcSpace.x1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _opener(BuildContext context, Color ink, double shape) {
    final type = context.type;
    final text = _status(context.chatStrings);
    final hue =
        context.dependOnInheritedWidgetOfExactType<AgentTint>()?.hue ??
        AgentHue.wing;
    return Semantics(
      container: true,
      button: true,
      label: [label, if (text.isNotEmpty) text].join('\n'),
      onTap: onOpen,
      excludeSemantics: true,
      child: Pressable(
        onTap: onOpen,
        builder: (context, press) => FocusRing(
          visible: press.focused,
          radius: shape,
          child: Opacity(
            opacity: press.pressed ? 0.6 : 1,
            child: SizedBox.expand(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: FcSpace.x3,
                  end: FcSpace.x2,
                ),
                child: Row(
                  spacing: FcSpace.x3,
                  children: [
                    AgentOrb(
                      hue: hue,
                      size: _orb,
                      emoji: emoji,
                      level: level,
                      state: switch (state) {
                        _ when needsYou => OrbState.needsYou,
                        FcVoiceState.listening when muted => OrbState.idle,
                        FcVoiceState.paused => OrbState.idle,
                        FcVoiceState.connecting ||
                        FcVoiceState.thinking => OrbState.working,
                        _ => OrbState.listening,
                      },
                    ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!hasHugeText(context))
                            FcOneLine(
                              title,
                              style: type.callout.copyWith(
                                color: ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          FcOneLine(
                            text.isEmpty ? title : text,
                            style: type.footnote.copyWith(color: ink),
                          ),
                        ],
                      ),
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

  String _status(FcChatStrings words) => switch (state) {
    FcVoiceState.listening when muted => words.muted,
    _ when status != null => status!,
    FcVoiceState.connecting => words.connecting,
    FcVoiceState.listening => words.listening,
    FcVoiceState.thinking => words.thinking,
    FcVoiceState.speaking => words.speaking,
    FcVoiceState.paused => '',
  };
}

/// Smaller than on the page, and as easy to hit as any button.
class _Round extends StatelessWidget {
  const _Round({
    required this.icon,
    required this.label,
    required this.ground,
    required this.ink,
    required this.onPressed,
  });

  final FcIcon icon;
  final String label;
  final Color ground;
  final Color ink;
  final VoidCallback onPressed;

  static const double _target = 48;
  static const double _size = 36;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    onTap: onPressed,
    excludeSemantics: true,
    child: Pressable(
      onTap: onPressed,
      builder: (context, state) => SizedBox.square(
        dimension: _target,
        child: Center(
          child: FocusRing(
            visible: state.focused,
            radius: _size / 2,
            child: Container(
              width: _size,
              height: _size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: state.pressed || state.hovered
                    ? Color.alphaBlend(context.colors.pressed, ground)
                    : ground,
              ),
              child: FcIconView(icon, size: 20, color: ink),
            ),
          ),
        ),
      ),
    ),
  );
}
