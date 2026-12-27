import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';
import 'haptics.dart';
import 'labeled.dart';
import 'slider_apple.dart';
import 'toggles_apple.dart';
import 'toggles_material.dart';

/// On or off, takes effect at once. In a list use `FcSwitchRow`.
class FcSwitch extends StatelessWidget {
  const FcSwitch({
    required this.value,
    required this.onChanged,
    this.label,
    this.focusNode,
    super.key,
  });

  final bool value;

  /// Null disables the switch.
  final ValueChanged<bool>? onChanged;

  /// For screen readers, when nothing next to it says what it switches.
  final String? label;

  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    void change(bool value) {
      FcHaptics.toggled();
      onChanged!(value);
    }

    return Labeled(
      label: label,
      child: context.fc.isApple
          ? AppleSwitch(
              value: value,
              onChanged: onChanged == null ? null : change,
              focusNode: focusNode,
            )
          : MaterialFcSwitch(
              value: value,
              onChanged: onChanged == null ? null : change,
              focusNode: focusNode,
            ),
    );
  }
}

/// A value out of a range.
class FcSlider extends StatelessWidget {
  const FcSlider({
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.format,
    this.onChangeEnd,
    super.key,
  }) : assert(min < max, 'An empty range'),
       assert(value >= min && value <= max, 'Outside of the range'),
       assert(divisions == null || divisions > 0, 'No steps');

  final double value;

  /// Null disables the slider.
  final ValueChanged<double>? onChanged;

  final double min;
  final double max;

  /// Number of steps, or null for any value.
  final int? divisions;

  /// What it changes, for screen readers.
  final String? label;

  /// The value in words, for screen readers and the bubble above the handle.
  /// Defaults to a percentage of the range.
  final String Function(double value)? format;

  /// Called once when the user lets go, for work that is too expensive for every
  /// step.
  final ValueChanged<double>? onChangeEnd;

  String _words(double value) =>
      format?.call(value) ?? '${((value - min) / (max - min) * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    void change(double value) {
      if (value == this.value) return;
      if (divisions != null) FcHaptics.selection();
      onChanged!(value);
    }

    return Labeled(
      label: label,
      child: context.fc.isApple
          ? AppleSlider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              words: _words,
              onChanged: onChanged == null ? null : change,
              onChangeEnd: onChangeEnd,
            )
          : MaterialFcSlider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              words: _words,
              onChanged: onChanged == null ? null : change,
              onChangeEnd: onChangeEnd,
            ),
    );
  }
}

/// One of several things that can be on together, or a consent. In a list use
/// `FcCheckRow.multiple`.
class FcCheckbox extends StatelessWidget {
  const FcCheckbox({
    required this.value,
    required this.onChanged,
    this.label,
    super.key,
  });

  /// Null shows a dash: some of the things below it are on.
  final bool? value;

  /// Null disables the box. A dash becomes true.
  final ValueChanged<bool>? onChanged;

  /// For screen readers, when nothing next to it says what it is for.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final toggle = onChanged == null
        ? null
        : () {
            FcHaptics.toggled();
            onChanged(!(value ?? false));
          };
    return Labeled(
      label: label,
      child: context.fc.isApple
          ? AppleCheckbox(value: value, onToggle: toggle)
          : MaterialFcCheckbox(value: value, onToggle: toggle),
    );
  }
}
