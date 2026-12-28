import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/colors.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../material/own_layer.dart';
import '../../material/step_clock.dart';
import 'breathing.dart';
import 'orb_painter.dart';

/// What an agent is doing, as its orb shows it.
enum OrbState {
  /// Still.
  idle,

  /// Breathes.
  working,

  /// Follows the voice.
  listening,

  /// An amber ring: it waits for an answer.
  needsYou,

  /// A red badge.
  failed,

  /// Gray: its machine is not reachable or it is turned off.
  off,
}

/// The agent. Three colors that blend in a sphere, with an emoji or a picture on
/// top if the user chose one.
///
/// Moves only in [OrbState.working] and [OrbState.listening], only while it can be
/// seen, and never with reduced motion: 24 times per second when it is large or
/// follows a voice, and 8 times when it is small. There a step is a fraction of
/// a point, and every step is a picture.
class AgentOrb extends StatelessWidget {
  const AgentOrb({
    required this.hue,
    this.size = 40,
    this.state = OrbState.idle,
    this.emoji,
    this.image,
    this.level,
    this.label,
    super.key,
  });

  final AgentHue hue;

  /// Diameter. The ring of [OrbState.needsYou] fits inside, and the light around
  /// an orb that works or listens reaches a little beyond.
  final double size;

  final OrbState state;
  final String? emoji;

  /// Covers the sphere.
  final ImageProvider? image;

  /// Loudness from 0 to 1, for [OrbState.listening].
  final ValueListenable<double>? level;

  /// For screen readers, when no text next to it names the agent.
  final String? label;

  // Not a picture for a screen reader: a row that contains one would be read as a
  // picture and not as something to press.
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: ExcludeSemantics(
      child: SizedBox.square(dimension: size, child: _LiveOrb(this)),
    ),
  );
}

class _LiveOrb extends StatefulWidget {
  const _LiveOrb(this.orb);

  final AgentOrb orb;

  @override
  State<_LiveOrb> createState() => _LiveOrbState();
}

class _LiveOrbState extends State<_LiveOrb>
    with SingleTickerProviderStateMixin {
  /// From the previous mood to the current one.
  late final _change = AnimationController(vsync: this, value: 1);
  static const _mist = Color(0xFFFFFFFF);

  final _steps = _Steps();
  late final _repaint = Listenable.merge([_change, _steps]);

  late OrbMood _from;
  OrbMood? _to;
  var _seconds = 0.0;
  var _level = 0.0;

  /// How often it moves, in steps of the [StepClock]. 0 while it is still.
  var _every = 0;

  /// Steps in a row after which nothing was painted.
  var _unseen = 0;

  OrbMood get _mood =>
      OrbMood.lerp(_from, _to!, Curves.easeInOutCubic.transform(_change.value));

  OrbFrame _frame() => OrbFrame(_mood, seconds: _seconds, level: _level);

  static OrbMood _moodOf(AgentOrb orb, FcColors colors, {required bool still}) {
    final own = colors.hue(orb.hue).orb;
    return switch (orb.state) {
      OrbState.idle => OrbMood(colors: own),
      OrbState.working => OrbMood(colors: own, life: still ? 0 : 1, glow: 1),
      OrbState.listening => OrbMood(
        colors: own,
        voice: still ? 0 : 1,
        glow: still ? 1 : 0.6,
      ),
      OrbState.needsYou => OrbMood(colors: own, ring: 1),
      OrbState.failed => OrbMood(colors: own, failed: 1),
      OrbState.off => OrbMood(
        // Halfway to the page: a trace of itself.
        colors: [
          for (final color in colors.hue(AgentHue.graphite).orb)
            Color.lerp(color, colors.page, 0.45)!,
        ],
        dim: 1,
      ),
    };
  }

  void _update({required bool animate}) {
    final motion = context.fc.motion;
    final next = _moodOf(widget.orb, context.colors, still: motion.reduced);
    if (_to == null) {
      _from = _to = next;
    } else {
      final now = _frame().mood;
      _from = now;
      _to = next;
      if (animate) {
        // A change of the state is a fade, which reduced motion allows.
        _change.duration = motion.reduced
            ? motion.duration(FcMove.fade)
            : const Duration(milliseconds: 500);
        _change.forward(from: 0).whenCompleteOrCancel(_sync);
      } else {
        _change.value = 1;
      }
    }
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    final run =
        (_to!.moves || (_change.isAnimating && _from.moves)) &&
        _unseen <= 3 &&
        TickerMode.valuesOf(context).enabled;
    final every = !run
        ? 0
        : widget.orb.size <= 64 && _to!.voice == 0
        ? 3
        : 1;
    if (every == _every) return;
    setState(() => _every = every);
    run
        ? StepClock.instance.add(_step, every: every)
        : StepClock.instance.remove(_step);
  }

  void _step() {
    // Scrolled out of view, or covered: wait for the next paint.
    if (++_unseen > 3) {
      _sync();
      return;
    }
    _seconds += _every / StepClock.rate;
    final level = (widget.orb.level?.value ?? 0).clamp(0.0, 1.0);
    // Follows a voice quickly and lets go slowly.
    _level += (level - _level) * (level > _level ? 0.55 : 0.18);
    _steps.notify();
  }

  void _painted() {
    final hidden = _unseen > 3 || (_every == 0 && _unseen > 0);
    _unseen = 0;
    if (hidden) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _sync());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another theme or another route on top: no state of the agent changed.
    _update(animate: false);
  }

  @override
  void didUpdateWidget(_LiveOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.orb.state != oldWidget.orb.state ||
        widget.orb.hue != oldWidget.orb.hue) {
      _update(animate: true);
    }
  }

  @override
  void dispose() {
    StepClock.instance.remove(_step);
    _change.dispose();
    _steps.dispose();
    super.dispose();
  }

  Widget? _face() {
    final AgentOrb(:image, :emoji, :size, :state) = widget.orb;
    final Widget face;
    if (image != null) {
      face = ClipOval(
        child: Image(
          image: image,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // The sphere stays visible while the picture loads or if it is gone.
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      );
    } else if (emoji != null) {
      face = DecoratedBox(
        // Mist behind it: a red animal on a red sphere would vanish.
        decoration: BoxDecoration(
          gradient: RadialGradient(
            radius: 0.46,
            colors: [
              _mist.withValues(alpha: 0.62),
              _mist.withValues(alpha: 0.42),
              _mist.withValues(alpha: 0),
            ],
            stops: const [0, 0.6, 1],
          ),
        ),
        child: Center(
          child: Text(
            emoji,
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: size * 0.52, height: 1.15),
          ),
        ),
      );
    } else {
      return null;
    }
    return Breathing(
      steps: _repaint,
      scale: () => _frame().radius(size) / (size / 2),
      child: AnimatedOpacity(
        opacity: state == OrbState.off ? 0.5 : 1,
        duration: context.fc.motion.duration(FcMove.fade),
        child: face,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final danger = colors.tone(FcTone.danger);
    final failed = _to!.failed > 0 || _mood.failed > 0;
    final sphere = CustomPaint(
      painter: OrbPainter(
        frame: _frame,
        onDark: colors.isDark,
        onPaint: _painted,
        repaint: _repaint,
      ),
      child: _face(),
    );
    return OwnLayer(
      enabled: _every > 0,
      child: CustomPaint(
        foregroundPainter: OrbMarksPainter(
          frame: _frame,
          ring: colors.tone(FcTone.needsYou).solid,
          badge: danger.solid,
          onBadge: danger.onSolid,
          repaint: _repaint,
        ),
        child: ClipPath(
          clipper: OrbBadgeClipper(_frame, reclip: _repaint),
          clipBehavior: failed ? Clip.antiAlias : Clip.none,
          child: sphere,
        ),
      ),
    );
  }
}

class _Steps extends ChangeNotifier {
  void notify() => notifyListeners();
}
