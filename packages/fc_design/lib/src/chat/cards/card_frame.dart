import 'package:flutter/widgets.dart';

import '../../controls/announce.dart';
import '../../controls/button.dart';
import '../../controls/feedback/surfaces.dart';
import '../../controls/identity/agent_orb.dart';
import '../../foundation/colors.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../material/soft_size.dart';
import '../markdown/direction.dart';
import '../quiet.dart';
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
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: FcCard(
        child: _OnCard(
          builder: (context) => SoftSize(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (widget.symbol case final symbol?)
                      _Symbol(symbol, size: size)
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
                      child: Semantics(
                        header: true,
                        liveRegion: _announces && !fc.isApple,
                        child: NaturalText(
                          widget.title,
                          style: fc.type.headline.copyWith(color: colors.text),
                        ),
                      ),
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
    );
  }
}

class _Symbol extends StatelessWidget {
  const _Symbol(this.icon, {required this.size});

  final FcIcon icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tone = context.colors.tone(FcTone.needsYou);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tone.container, shape: BoxShape.circle),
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
      child: Text(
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
            child: Text(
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
/// nearly the color of the card; the page is what they stand out with there.
class _OnCard extends StatelessWidget {
  const _OnCard({required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    if (fc.isApple) return Builder(builder: builder);
    final colors = fc.colors;
    return FcTheme(
      data: fc.copyWith(
        colors: FcColors(
          brightness: colors.brightness,
          highContrast: colors.highContrast,
          page: colors.page,
          groupedPage: colors.groupedPage,
          card: colors.card,
          raised: colors.raised,
          well: colors.well,
          fill: colors.page,
          pressed: colors.pressed,
          line: colors.line,
          outline: colors.outline,
          text: colors.text,
          textSecondary: colors.textSecondary,
          textTertiary: colors.textTertiary,
          accent: colors.accent,
          onAccent: colors.onAccent,
          accentContainer: colors.accentContainer,
          onAccentContainer: colors.onAccentContainer,
          scrim: colors.scrim,
          shadow: colors.shadow,
        ),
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
            child: Text(
              context.chatStrings.expiresIn(time),
              style: context.type.footnote.copyWith(
                color: context.colors.tone(FcTone.needsYou).ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
  );
}
