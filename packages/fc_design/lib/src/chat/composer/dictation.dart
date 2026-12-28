import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/button.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'layout.dart';
import 'round_button.dart';

/// The user speaks and the app writes. The composer shows this in place of the text,
/// which stays as it was.
@immutable
final class FcDictation {
  const FcDictation({
    required this.level,
    required this.onDone,
    required this.onCancel,
    this.text = '',
  });

  /// Loudness from 0 to 1. Each change draws one more bar, so about ten per second
  /// are enough.
  final ValueListenable<double> level;

  /// What has been understood so far.
  final String text;

  /// Puts the words into the draft, with `FcComposerController.insert`.
  final VoidCallback onDone;
  final VoidCallback onCancel;
}

class DictationView extends StatelessWidget {
  const DictationView(this.dictation, {super.key});

  final FcDictation dictation;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.chatStrings;
    final hasText = dictation.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.all(RenderComposerLayout.inset),
      child: Row(
        children: [
          FcIconButton(
            icon: FcIcon.close,
            label: context.strings.cancel,
            tint: quietTint(fc.colors),
            onPressed: dictation.onCancel,
          ),
          const SizedBox(width: FcSpace.x1),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasText)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight:
                          MediaQuery.textScalerOf(context).scale(22) * 4.2,
                    ),
                    // The newest words are at the end.
                    child: SingleChildScrollView(
                      reverse: true,
                      child: WholeWords(
                        dictation.text,
                        style: fc.type.body.copyWith(color: fc.colors.text),
                      ),
                    ),
                  ),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: words.listening,
                  child: SizedBox(
                    height: hasText ? 24 : 32,
                    child: LevelBars(level: dictation.level),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: FcSpace.x1),
          RoundButton(
            icon: FcIcon.check,
            label: words.stopDictating,
            onPressed: dictation.onDone,
          ),
        ],
      ),
    );
  }
}

/// The loudness of the last seconds as bars that move away from the end. Draws only
/// when [level] changes.
class LevelBars extends StatefulWidget {
  const LevelBars({required this.level, super.key});

  final ValueListenable<double> level;

  @override
  State<LevelBars> createState() => _LevelBarsState();
}

class _LevelBarsState extends State<LevelBars> {
  /// Enough for the widest composer.
  static const _kept = 160;

  final _history = ValueNotifier<List<double>>(const []);

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_onLevel);
  }

  @override
  void didUpdateWidget(LevelBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level == widget.level) return;
    oldWidget.level.removeListener(_onLevel);
    widget.level.addListener(_onLevel);
  }

  @override
  void dispose() {
    widget.level.removeListener(_onLevel);
    _history.dispose();
    super.dispose();
  }

  void _onLevel() {
    final old = _history.value;
    _history.value = [
      ...old.skip(old.length < _kept ? 0 : 1),
      widget.level.value.clamp(0, 1).toDouble(),
    ];
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _BarsPainter(
        _history,
        color: AgentTint.of(context).solid,
        rest: context.colors.textTertiary.withValues(alpha: 0.5),
        direction: Directionality.of(context),
      ),
      size: Size.infinite,
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(
    this.history, {
    required this.color,
    required this.rest,
    required this.direction,
  }) : super(repaint: history);

  final ValueNotifier<List<double>> history;
  final Color color;
  final Color rest;
  final TextDirection direction;

  static const double _step = 5;
  static const double _width = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final levels = history.value;
    final paint = Paint();
    for (var i = 0; i * _step + _width <= size.width; i++) {
      final level = i < levels.length ? levels[levels.length - 1 - i] : null;
      final height = _width + (level ?? 0) * (size.height - _width);
      final fromEnd = i * _step + _width;
      final left = direction == TextDirection.ltr
          ? size.width - fromEnd
          : fromEnd - _width;
      paint.color = level == null ? rest : color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, (size.height - height) / 2, _width, height),
          const Radius.circular(_width / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.history != history ||
      old.color != color ||
      old.rest != rest ||
      old.direction != direction;
}
