import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import 'focus_mark.dart';

/// The switch of `material_ui` with a check in its handle, so that color is not
/// the only sign that it is on.
class MaterialFcSwitch extends StatelessWidget {
  const MaterialFcSwitch({
    required this.value,
    required this.onChanged,
    this.focusNode,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final FocusNode? focusNode;

  static const _track = Size(52, 32);

  static final _icon = WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.selected)
        ? Icon(FcIcon.check.data(apple: false))
        : null,
  );

  @override
  Widget build(BuildContext context) => FocusMark(
    shape: const StadiumBorder(),
    // Without the room for a finger.
    placesOf: (box) => [
      Rect.fromCenter(
        center: box.size.center(Offset.zero),
        width: _track.width,
        height: _track.height,
      ),
    ],
    child: Switch(
      value: value,
      onChanged: onChanged,
      focusNode: focusNode,
      thumbIcon: _icon,
    ),
  );
}

class MaterialFcSlider extends StatefulWidget {
  const MaterialFcSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.words,
    required this.onChanged,
    required this.onChangeEnd,
    super.key,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value) words;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<MaterialFcSlider> createState() => _MaterialFcSliderState();
}

class _MaterialFcSliderState extends State<MaterialFcSlider> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// One division, or a twentieth of the range as on every slider of Android.
  double _stepped(int direction) =>
      (widget.value +
              direction * (widget.max - widget.min) / (widget.divisions ?? 20))
          .clamp(widget.min, widget.max);

  void _step(int direction) {
    final next = _stepped(direction);
    widget.onChanged!(next);
    widget.onChangeEnd?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final Widget slider = SliderTheme(
      data: SliderTheme.of(context)
          .copyWith(thumbShape: _Handle(_focus, context.colors.focus)),
      child: Slider(
        focusNode: _focus,
        value: widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        label: widget.words(widget.value),
        inactiveColor: context.colors.accentContainer,
        onChanged: widget.onChanged,
        onChangeEnd: widget.onChangeEnd,
        // Lines up with the text above it; the handle has room of its own.
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
    );
    final enabled = widget.onChanged != null;
    final up = _stepped(1);
    final down = _stepped(-1);
    // The slider would give the words in its bubble as its name, and a screen
    // reader would say the value twice.
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => Semantics(
        container: true,
        slider: true,
        enabled: enabled,
        focusable: enabled,
        focused: enabled ? _focus.hasFocus : null,
        value: widget.words(widget.value),
        increasedValue: widget.words(up),
        decreasedValue: widget.words(down),
        onIncrease: enabled && up != widget.value ? () => _step(1) : null,
        onDecrease: enabled && down != widget.value ? () => _step(-1) : null,
        onFocus: enabled ? _focus.requestFocus : null,
        excludeSemantics: true,
        child: child,
      ),
      child: slider,
    );
  }
}

/// The handle, with the mark around it and not around the whole range.
class _Handle extends HandleThumbShape {
  const _Handle(this.focus, this.color);

  final FocusNode focus;
  final Color color;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    super.paint(
      context,
      center,
      activationAnimation: activationAnimation,
      enableAnimation: enableAnimation,
      isDiscrete: isDiscrete,
      labelPainter: labelPainter,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      textDirection: textDirection,
      value: value,
      textScaleFactor: textScaleFactor,
      sizeWithOverflow: sizeWithOverflow,
    );
    if (!focus.hasFocus ||
        FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {
      return;
    }
    final size = getPreferredSize(true, isDiscrete);
    MaterialOutline.paint(
      context.canvas,
      Rect.fromCenter(center: center, width: size.width, height: size.height),
      const StadiumBorder(),
      color: color,
    );
  }
}

class MaterialFcCheckbox extends StatelessWidget {
  const MaterialFcCheckbox({
    required this.value,
    required this.onToggle,
    super.key,
  });

  final bool? value;
  final VoidCallback? onToggle;

  /// The state layer around the box.
  static const double _halo = 40;

  @override
  Widget build(BuildContext context) => FocusMark(
    shape: const CircleBorder(),
    gap: 0,
    placesOf: (box) => [
      Rect.fromCircle(center: box.size.center(Offset.zero), radius: _halo / 2),
    ],
    child: Checkbox(
      value: value,
      tristate: value == null,
      onChanged: onToggle == null ? null : (_) => onToggle!(),
    ),
  );
}

/// A radio button or a box at the start of a row, which is the target itself.
class MaterialMark extends StatelessWidget {
  const MaterialMark({
    required this.selected,
    required this.multiple,
    required this.enabled,
    super.key,
  });

  final bool selected;
  final bool multiple;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ExcludeFocus(
      child: IgnorePointer(
        child: SizedBox.square(
          dimension: 24,
          // Without the room for a finger that the control brings.
          child: OverflowBox(
            maxWidth: 48,
            maxHeight: 48,
            child: multiple
                ? Checkbox(value: selected, onChanged: enabled ? (_) {} : null)
                : RadioGroup<bool>(
                    groupValue: selected,
                    onChanged: (_) {},
                    child: Radio<bool>(value: true, enabled: enabled),
                  ),
          ),
        ),
      ),
    ),
  );
}
