import 'package:flutter/widgets.dart';

import '../../controls/announce.dart';
import '../../controls/button.dart';
import '../../controls/feedback/surfaces.dart';
import '../../controls/ground.dart';
import '../../controls/identity/agent_orb.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../../material/soft_size.dart';
import '../markdown/direction.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import '../work/seconds.dart';
import 'decision.dart';

/// What all cards that wait for an answer share: who asks, how many wait, how
/// much time is left, and what has become of the answer.
class CardFrame extends StatefulWidget {
  const CardFrame({
    required this.title,
    required this.state,
    required this.body,
    required this.answers,
    this.id,
    this.symbol,
    this.emoji,
    this.image,
    this.index = 1,
    this.count = 1,
    this.expiresAt,
    this.onReconnect,
    this.onAskAgain,
    this.endsPlain = false,
    super.key,
  });

  final String title;
  final FcDecision state;

  /// Between the title and the answers.
  final List<Widget> body;

  /// Built only while there is something to answer.
  final Widget Function(BuildContext context, bool enabled) answers;

  /// Unique in the conversation, so that a screen reader hears of it once.
  final Object? id;

  /// In place of the orb of the agent.
  final FcIcon? symbol;
  final String? emoji;
  final ImageProvider? image;
  final int index;
  final int count;
  final DateTime? expiresAt;
  final VoidCallback? onReconnect;
  final VoidCallback? onAskAgain;

  /// Whether the answers end with a button without a ground. On Android its
  /// target is so much higher than its words that the card would look empty below.
  final bool endsPlain;

  @override
  State<CardFrame> createState() => _CardFrameState();
}

class _CardFrameState extends State<CardFrame> {
  /// Says to a screen reader that something waits, once and without taking the
  /// focus away.
  var _announces = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final memory = FcTranscript.memoryOf(context);
    final key = ('told', widget.id);
    if (widget.id == null || memory == null || widget.state.isOver) return;
    if (memory.containsKey(key)) return;
    memory[key] = true;
    _announces = true;
    announceOnApple(context, widget.title);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final state = widget.state;
    final waits = !state.isOver;
    final hue =
        context.dependOnInheritedWidgetOfExactType<AgentTint>()?.hue ??
        AgentHue.wing;
    final size = symbolSize(context, 32);
    // On Android the one thing that waits has a ground of its own, like the line
    // above the chats that counts it. Among groups it is a white card already.
    final stands = waits && !fc.isApple && !OnGroups.of(context);
    final isAlone = hasHugeText(context);
    final title = Semantics(
      header: true,
      liveRegion: _announces && !fc.isApple,
      child: NaturalText.label(
        widget.title,
        style: fc.type.headline.copyWith(color: colors.text),
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: FcCard(
        ground: stands ? colors.waiting : null,
        padding: EdgeInsets.fromLTRB(
          FcSpace.x4,
          FcSpace.x4,
          FcSpace.x4,
          widget.endsPlain && waits && !fc.isApple ? FcSpace.x1 : FcSpace.x4,
        ),
        // Everything is read where it stands: a question before its answers.
        child: Semantics(
          explicitChildNodes: true,
          child: _OnCard(
            stands: stands,
            builder: (context) => SoftSize(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    // Beside many lines it would be far from where they begin.
                    crossAxisAlignment: hasLargeText(context)
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      if (widget.symbol case final symbol?)
                        _Symbol(symbol, size: size, stands: stands)
                      else
                        AgentOrb(
                          hue: hue,
                          size: size,
                          emoji: widget.emoji,
                          image: widget.image,
                          state: waits ? OrbState.needsYou : OrbState.idle,
                        ),
                      const SizedBox(width: FcSpace.x3),
                      Expanded(
                        child: isAlone ? const SizedBox.shrink() : title,
                      ),
                      if (widget.count > 1 && waits)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: FcSpace.x2,
                          ),
                          child: _Count(
                            context.chatStrings.position(
                              widget.index,
                              widget.count,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (isAlone)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x2),
                      child: title,
                    ),
                  for (final part in widget.body)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x3),
                      child: part,
                    ),
                  if (state.text case final text?)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x3),
                      child: _Outcome(state: state, text: text),
                    ),
                  if (state.phase == FcDecisionPhase.offline &&
                      widget.onReconnect != null)
                    _Way(context.chatStrings.reconnect, widget.onReconnect!),
                  if (state.phase == FcDecisionPhase.expired &&
                      widget.onAskAgain != null)
                    _Way(context.chatStrings.askAgain, widget.onAskAgain!),
                  if (waits) ...[
                    if (widget.expiresAt case final moment?
                        when state.phase == FcDecisionPhase.waiting)
                      _Expiry(moment),
                    const SizedBox(height: FcSpace.x3),
                    widget.answers(
                      context,
                      state.phase == FcDecisionPhase.waiting,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Symbol extends StatelessWidget {
  const _Symbol(this.icon, {required this.size, required this.stands});

  final FcIcon icon;
  final double size;

  /// On a card that has the color of the symbol itself.
  final bool stands;

  @override
  Widget build(BuildContext context) {
    final tone = context.colors.tone(FcTone.needsYou);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: stands ? context.colors.fill : tone.container,
        shape: BoxShape.circle,
      ),
      child: FcIconView(icon, size: size * 0.56, color: tone.onContainer),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: context.colors.fill,
      shape: const StadiumBorder(),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2, vertical: 3),
      child: WholeWords(
        text,
        style: context.type.caption.copyWith(
          color: context.colors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.state, required this.text});

  final FcDecision state;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, ink) = switch (state.phase) {
      FcDecisionPhase.answered when state.positive => (
        FcIcon.check,
        colors.tone(FcTone.success).ink,
      ),
      FcDecisionPhase.answered => (FcIcon.close, colors.textSecondary),
      FcDecisionPhase.offline => (FcIcon.offline, colors.textSecondary),
      _ => (FcIcon.waiting, colors.textSecondary),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x2,
        children: [
          FcIconView(icon, size: symbolSize(context, 20), color: ink),
          Expanded(
            child: WholeWords(
              text,
              style: context.type.callout.copyWith(color: colors.text),
            ),
          ),
        ],
      ),
    );
  }
}

class _Way extends StatelessWidget {
  const _Way(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: FcSpace.x2),
    child: FcButton(
      label: label,
      kind: FcButtonKind.secondary,
      tint: AgentTint.of(context),
      expand: true,
      onPressed: onPressed,
    ),
  );
}

/// The roles for what stands on a card. On Android the ground of controls has
/// nearly the color of the card.
class _OnCard extends StatelessWidget {
  const _OnCard({required this.stands, required this.builder});

  /// On the ground of what needs the user.
  final bool stands;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    if (fc.isApple) return Builder(builder: builder);
    return FcTheme(
      data: fc.copyWith(
        colors: stands
            ? fc.colors.onWaiting
            : fc.colors.onCard(context.pageBelow),
      ),
      child: Builder(builder: builder),
    );
  }
}

/// Counts down in the last minute only: before that a clock would be pressure.
class _Expiry extends StatelessWidget {
  const _Expiry(this.moment);

  final DateTime moment;

  static const _last = Duration(minutes: 1);

  @override
  Widget build(BuildContext context) => SecondsBuilder.until(
    moment,
    from: _last,
    builder: (context, time) => time > _last || time == Duration.zero
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(top: FcSpace.x3),
            child: WholeWords(
              context.chatStrings.expiresIn(time),
              style: context.type.footnote.copyWith(
                // On its own color the ink could hardly be read.
                color: context.fc.isApple
                    ? context.colors.tone(FcTone.needsYou).ink
                    : context.colors.tone(FcTone.needsYou).onContainer,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
  );
}
