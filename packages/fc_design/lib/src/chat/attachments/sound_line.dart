import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/focus_mark.dart';
import '../../controls/haptics.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../../material/own_layer.dart';
import '../../material/step_clock.dart';
import '../strings.dart';
import 'sound.dart';

/// Where a recording is and how much is left. A tap or a drag goes elsewhere, and
/// so do the arrow keys and a screen reader.
///
/// Moves only while it plays and is on the screen, and in steps of about a pixel.
class SoundLine extends StatefulWidget {
  const SoundLine({
    required this.sound,
    required this.name,
    required this.ink,
    required this.active,
    this.detail,
    super.key,
  });

  final FcSound sound;
  final String name;

  /// In place of the length while nobody knows it.
  final String? detail;
  final Color ink;
  final Color active;

  @override
  State<SoundLine> createState() => _SoundLineState();
}

class _SoundLineState extends State<SoundLine> {
  /// Of the arrow keys and a screen reader.
  static const _leap = Duration(seconds: 5);

  late final ValueNotifier<Duration> _place = ValueNotifier(widget.sound.place);

  /// Under the finger, before it lets go.
  Duration? _aim;
  var _ticking = false;
  var _focused = false;

  /// Steps in a row after which nothing was painted.
  var _unseen = 0;

  FcSound get _sound => widget.sound;

  @override
  void initState() {
    super.initState();
    _sound.addListener(_onSound);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SoundLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sound == widget.sound) return;
    oldWidget.sound.removeListener(_onSound);
    _sound.addListener(_onSound);
    _place.value = _sound.place;
    _sync();
  }

  @override
  void dispose() {
    _sound.removeListener(_onSound);
    StepClock.instance.remove(_step);
    _place.dispose();
    super.dispose();
  }

  void _onSound() {
    if (!mounted) return;
    _place.value = _aim ?? _sound.place;
    setState(_sync);
  }

  void _sync() {
    final run =
        _sound.state == FcSoundState.playing &&
        _unseen <= 3 &&
        TickerMode.valuesOf(context).enabled;
    if (run) {
      StepClock.instance.add(_step, every: _stride);
    } else if (_ticking) {
      StepClock.instance.remove(_step);
    }
    _ticking = run;
  }

  /// A long recording moves by less than a pixel in a step of the clock.
  int get _stride => switch (_sound.length) {
    final length? when length < const Duration(seconds: 30) => 2,
    final length? when length < const Duration(minutes: 2) => 4,
    _ => 12,
  };

  void _step() {
    // Scrolled out of view, or covered: wait for the next paint.
    if (++_unseen > 3) return setState(_sync);
    if (_aim == null) _place.value = _sound.place;
  }

  void _onPaint() {
    final wasHidden = _unseen > 3;
    _unseen = 0;
    if (!wasHidden) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _place.value = _aim ?? _sound.place;
      setState(_sync);
    });
  }

  void _drag(double x) {
    final length = _sound.length;
    if (length == null) return;
    final share = (x / context.size!.width).clamp(0.0, 1.0);
    _place.value = _aim = length * share;
  }

  void _drop() {
    final aim = _aim;
    if (aim == null) return;
    _aim = null;
    FcHaptics.selection();
    _sound.seek(aim);
    _place.value = aim;
  }

  Duration _near(Duration place) {
    final length = _sound.length ?? Duration.zero;
    if (place < Duration.zero) return Duration.zero;
    return place > length ? length : place;
  }

  void _move(Duration by) {
    final place = _near(_sound.place + by);
    _sound.seek(place);
    _place.value = place;
    // What a screen reader says about it is new.
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final length = _sound.length;
    final canMove = length != null && length > Duration.zero;
    String at(Duration place) => words.placeOf(_near(place), length!);
    final style = context.type.caption.copyWith(
      color: widget.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      container: true,
      slider: canMove ? true : null,
      label: widget.name,
      value: canMove ? at(_sound.place) : widget.detail,
      increasedValue: canMove ? at(_sound.place + _leap) : null,
      decreasedValue: canMove ? at(_sound.place - _leap) : null,
      onIncrease: canMove ? () => _move(_leap) : null,
      onDecrease: canMove ? () => _move(-_leap) : null,
      // It moves on without telling, which would interrupt the recording.
      onDidGainAccessibilityFocus: () => setState(() {}),
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: canMove,
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowRight): _LeapIntent(1),
          SingleActivator(LogicalKeyboardKey.arrowLeft): _LeapIntent(-1),
        },
        actions: {
          _LeapIntent: CallbackAction<_LeapIntent>(
            onInvoke: (intent) => _move(_leap * intent.direction),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: canMove
              ? (details) {
                  _drag(details.localPosition.dx);
                  _drop();
                }
              : null,
          onHorizontalDragStart: canMove
              ? (details) => _drag(details.localPosition.dx)
              : null,
          onHorizontalDragUpdate: canMove
              ? (details) => _drag(details.localPosition.dx)
              : null,
          onHorizontalDragEnd: canMove ? (_) => _drop() : null,
          onHorizontalDragCancel: () => _aim = null,
          child: OwnLayer(
            enabled: _ticking,
            child: ListenableBuilder(
              listenable: _place,
              builder: (context, _) {
                final place = canMove ? _near(_place.value) : Duration.zero;
                final isBegun = place > Duration.zero;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CustomPaint(
                      size: const Size(double.infinity, FcSpace.x5),
                      painter: _LinePainter(
                        share: canMove
                            ? place.inMicroseconds / length.inMicroseconds
                            : null,
                        isHeld: _aim != null || _focused,
                        outline: _focused && !context.fc.isApple
                            ? context.colors.focus
                            : null,
                        active: widget.active,
                        track: widget.ink.withValues(alpha: 0.3),
                        onPaint: _onPaint,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        textDirection: TextDirection.ltr,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: WholeWords(
                              !canMove
                                  ? widget.detail ?? ''
                                  : clockText(isBegun ? place : length),
                              maxLines: 1,
                              textDirection: canMove ? TextDirection.ltr : null,
                              style: style,
                            ),
                          ),
                          if (isBegun)
                            WholeWords(
                              '−${clockText(length! - place)}',
                              maxLines: 1,
                              textDirection: TextDirection.ltr,
                              style: style,
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LeapIntent extends Intent {
  const _LeapIntent(this.direction);

  final int direction;
}

/// "0:14", "1:02:09": how players write a time everywhere.
String clockText(Duration time) {
  final seconds = (time.inMilliseconds / 1000).round();
  String two(int number) => '$number'.padLeft(2, '0');
  final rest = two(seconds % 60);
  final minutes = seconds ~/ 60;
  return minutes < 60
      ? '$minutes:$rest'
      : '${minutes ~/ 60}:${two(minutes % 60)}:$rest';
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.share,
    required this.isHeld,
    required this.active,
    required this.track,
    required this.onPaint,
    this.outline,
  });

  /// Null while nobody knows how long it is.
  final double? share;
  final bool isHeld;
  final Color active;
  final Color track;
  final VoidCallback onPaint;

  /// Around the knob while it has the focus on Android.
  final Color? outline;

  static const double _height = 4;
  static const double _knob = 6;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    final y = size.height / 2;
    RRect bar(double to) => RRect.fromLTRBR(
      0,
      y - _height / 2,
      to,
      y + _height / 2,
      const Radius.circular(_height / 2),
    );
    canvas.drawRRect(bar(size.width), Paint()..color = track);
    final share = this.share;
    if (share == null) return;
    // The knob stays inside at both ends.
    final x = _knob + share * (size.width - 2 * _knob);
    canvas
      ..drawRRect(bar(x), Paint()..color = active)
      ..drawCircle(
        Offset(x, y),
        isHeld ? _knob * 1.5 : _knob,
        Paint()..color = active,
      );
    if (outline case final color?) {
      MaterialOutline.paint(
        canvas,
        Rect.fromCircle(center: Offset(x, y), radius: _knob * 1.5),
        const CircleBorder(),
        color: color,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter oldDelegate) =>
      share != oldDelegate.share ||
      isHeld != oldDelegate.isHeld ||
      outline != oldDelegate.outline ||
      active != oldDelegate.active ||
      track != oldDelegate.track;
}
