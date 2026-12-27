import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';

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

  static final _icon = WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.selected)
        ? Icon(FcIcon.check.data(apple: false))
        : null,
  );

  @override
  Widget build(BuildContext context) => Switch(
    value: value,
    onChanged: onChanged,
    focusNode: focusNode,
    thumbIcon: _icon,
  );
}

class MaterialFcSlider extends StatelessWidget {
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
  Widget build(BuildContext context) => Slider(
    value: value,
    min: min,
    max: max,
    divisions: divisions,
    label: words(value),
    inactiveColor: context.colors.accentContainer,
    semanticFormatterCallback: words,
    onChanged: onChanged,
    onChangeEnd: onChangeEnd,
    // Lines up with the text above it; the handle has room of its own.
    padding: const EdgeInsets.symmetric(horizontal: 4),
  );
}

class MaterialFcCheckbox extends StatelessWidget {
  const MaterialFcCheckbox({
    required this.value,
    required this.onToggle,
    super.key,
  });

  final bool? value;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) => Checkbox(
    value: value,
    tristate: value == null,
    onChanged: onToggle == null ? null : (_) => onToggle!(),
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
