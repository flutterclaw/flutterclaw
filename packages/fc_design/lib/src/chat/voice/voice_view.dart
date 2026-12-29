import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/identity/agent_orb.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../strings.dart';
import 'captions.dart';
import 'voice_button.dart';

enum FcVoiceState {
  connecting,
  listening,
  thinking,
  speaking,

  /// Nobody listens or speaks until the user taps the orb. Costs nothing.
  paused,
}

/// A spoken conversation that fills the page.
///
/// The orb follows the voice of whoever speaks, and what is said is written below it.
class FcVoiceView extends StatelessWidget {
  const FcVoiceView({
    required this.state,
    required this.onEnd,
    this.status,
    this.level,
    this.captions = const [],
    this.showCaptions = true,
    this.onCaptions,
    this.muted = false,
    this.onMute,
    this.speaker = false,
    this.onSpeaker,
    this.onPicture,
    this.pictureLabel = '',
    this.onKeyboard,
    this.onMinimize,
    this.onInterrupt,
    this.interruptHint,
    this.note,
    this.card,
    this.emoji,
    this.image,
    super.key,
  });

  final FcVoiceState state;

  /// In place of the usual word for [state], which [FcVoiceState.paused] does not
  /// have.
  final String? status;

  /// Loudness from 0 to 1 of whoever speaks now.
  final ValueListenable<double>? level;

  /// From the oldest to the newest. The last one may still grow.
  final List<FcCaption> captions;
  final bool showCaptions;
  final ValueChanged<bool>? onCaptions;

  /// The agent hears nothing.
  final bool muted;
  final ValueChanged<bool>? onMute;

  /// Loud, and not at the ear.
  final bool speaker;
  final ValueChanged<bool>? onSpeaker;

  /// Adds a picture to what is said next. [pictureLabel] says so to screen readers.
  final VoidCallback? onPicture;
  final String pictureLabel;

  /// Goes on in writing.
  final VoidCallback? onKeyboard;

  /// Goes on in an `FcCallStrip` above the other pages.
  final VoidCallback? onMinimize;
  final VoidCallback onEnd;

  /// A tap on the orb, in every state: the agent stops to speak and listens, the
  /// user has finished, or it goes on after a pause. Null when it does nothing.
  final VoidCallback? onInterrupt;

  /// "Tap to interrupt", below the state while it speaks.
  final String? interruptHint;

  /// Why something does not work: "The connection is weak".
  final String? note;

  /// Something that needs an answer now, like an `FcApprovalCard`. Takes the place of
  /// the captions.
  final Widget? card;

  /// Of the agent, on its orb.
  final String? emoji;
  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth > constraints.maxHeight * 1.2;
        return DecoratedBox(
          decoration: BoxDecoration(
            // A light from the orb that ends before the words begin.
            gradient: RadialGradient(
              center: wide
                  ? const AlignmentDirectional(-0.5, -0.15)
                  : const Alignment(0, -0.45),
              radius: 0.95,
              colors: [
                Color.lerp(
                  fc.colors.page,
                  tint.container,
                  fc.colors.isDark ? 0.7 : 0.9,
                )!,
                fc.colors.page,
              ],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  padding.left,
                  padding.top + FcSpace.x4,
                  padding.right,
                  padding.bottom + FcSpace.x4,
                ),
                child: _content(
                  context,
                  constraints.maxHeight - padding.vertical - FcSpace.x8,
                  wide: wide,
                ),
              ),
              if (onMinimize case final onMinimize?)
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  child: Padding(
                    padding:
                        padding.copyWith(bottom: 0) +
                        const EdgeInsets.all(FcSpace.x2),
                    child: FcIconButton(
                      icon: FcIcon.down,
                      label: context.chatStrings.minimize,
                      onPressed: onMinimize,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context, double height, {required bool wide}) {
    // What needs an answer needs the room as well.
    final share = card == null ? 0.26 : 0.16;
    final room = height * (wide ? 0.45 : share);
    final isLargeText = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final orb = _Speaker(
      view: this,
      size: room.clamp(72, switch (card) {
        null => 208,
        _ when isLargeText => 72,
        _ => 120,
      }),
    );
    final margin = EdgeInsets.symmetric(
      horizontal: FcWidth.of(context).margin + FcSpace.x2,
    );
    final text = card == null
        ? showCaptions
              ? Padding(
                  padding: margin,
                  child: CaptionsView(
                    captions,
                    alignment: wide ? Alignment.center : Alignment.topCenter,
                  ),
                )
              : const SizedBox.expand()
        : Align(
            alignment: wide ? Alignment.center : Alignment.topCenter,
            child: SingleChildScrollView(
              padding: margin,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: FcSpace.form),
                child: card,
              ),
            ),
          );
    // Long words in large letters scroll below the orb.
    final speaker = SingleChildScrollView(child: orb);
    final above = card == null || !isLargeText ? height * 0.06 : 0.0;
    return Column(
      children: [
        Expanded(
          child: wide
              ? Row(
                  children: [
                    Expanded(child: Center(child: speaker)),
                    Expanded(child: text),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, constraints) => Column(
                    children: [
                      SizedBox(height: above),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: math.max(
                            0,
                            // What is said has some room as well.
                            (constraints.maxHeight - above - FcSpace.x6) * 0.8,
                          ),
                        ),
                        child: speaker,
                      ),
                      const SizedBox(height: FcSpace.x6),
                      Expanded(child: text),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: FcSpace.x4),
        _Controls(this),
      ],
    );
  }
}

class _Speaker extends StatelessWidget {
  const _Speaker({required this.view, required this.size});

  final FcVoiceView view;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.chatStrings;
    final hue =
        context.dependOnInheritedWidgetOfExactType<AgentTint>()?.hue ??
        AgentHue.wing;
    final mute = view.muted && view.state == FcVoiceState.listening;
    final text = switch (view.state) {
      _ when mute => words.muted,
      _ when view.status != null => view.status!,
      FcVoiceState.connecting => words.connecting,
      FcVoiceState.listening => words.listening,
      FcVoiceState.thinking => words.thinking,
      FcVoiceState.speaking => words.speaking,
      FcVoiceState.paused => '',
    };
    final interrupt = view.onInterrupt;
    final hint = view.note ?? (interrupt == null ? null : view.interruptHint);
    return Semantics(
      container: true,
      liveRegion: true,
      button: interrupt == null ? null : true,
      onTap: interrupt,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: interrupt,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentOrb(
              hue: hue,
              size: size,
              emoji: view.emoji,
              image: view.image,
              level: view.level,
              state: switch (view.state) {
                _ when mute => OrbState.idle,
                FcVoiceState.paused => OrbState.idle,
                FcVoiceState.connecting ||
                FcVoiceState.thinking => OrbState.working,
                _ => OrbState.listening,
              },
            ),
            const SizedBox(height: FcSpace.x5),
            AnimatedSwitcher(
              duration: fc.motion.duration(FcMove.fade),
              child: Padding(
                key: ValueKey(text),
                padding: const EdgeInsets.symmetric(horizontal: FcSpace.x6),
                child: WholeWords(
                  text,
                  textAlign: TextAlign.center,
                  style: fc.type.headline.copyWith(color: fc.colors.text),
                ),
              ),
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FcSpace.x6,
                  vertical: 2,
                ),
                child: WholeWords(
                  hint,
                  textAlign: TextAlign.center,
                  style: fc.type.callout.copyWith(
                    color: fc.colors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls(this.view);

  final FcVoiceView view;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: FcSpace.x3,
        runSpacing: FcSpace.x3,
        children: [
          if (view.onMute case final onMute?)
            VoiceButton(
              icon: view.muted ? FcIcon.micOff : FcIcon.mic,
              label: view.muted ? words.unmute : words.mute,
              selected: view.muted,
              onPressed: () => onMute(!view.muted),
            ),
          if (view.onSpeaker case final onSpeaker?)
            VoiceButton(
              icon: view.speaker ? FcIcon.speaker : FcIcon.speakerOff,
              label: words.speaker,
              selected: view.speaker,
              isToggle: true,
              onPressed: () => onSpeaker(!view.speaker),
            ),
          if (view.onCaptions case final onCaptions?)
            VoiceButton(
              icon: FcIcon.captions,
              label: words.captions,
              selected: view.showCaptions,
              isToggle: true,
              onPressed: () => onCaptions(!view.showCaptions),
            ),
          if (view.onPicture case final onPicture?)
            VoiceButton(
              icon: FcIcon.camera,
              label: view.pictureLabel,
              onPressed: onPicture,
            ),
          if (view.onKeyboard case final onKeyboard?)
            VoiceButton(
              icon: FcIcon.keyboard,
              label: words.keyboard,
              onPressed: onKeyboard,
            ),
          VoiceButton(
            icon: FcIcon.endCall,
            label: words.end,
            danger: true,
            onPressed: view.onEnd,
          ),
        ],
      ),
    );
  }
}
