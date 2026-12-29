import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// Asks for the value of one variable or header, which nobody sees again.
class VariableField extends StatelessWidget {
  const VariableField({
    required this.name,
    required this.controller,
    this.isSaved = false,
    this.onChanged,
    this.onRemove,
    super.key,
  });

  final String name;
  final TextEditingController controller;

  /// Whether there is a value that stays when nothing is typed.
  final bool isSaved;
  final VoidCallback? onChanged;

  /// Takes the field away, with the value that is saved for it.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final field = FcFieldRow(
      label: name,
      controller: controller,
      hint: isSaved
          ? context.words.servicesKeySaved
          : context.words.servicesVariableMissing,
      secret: true,
      pasteButton: true,
      autocorrect: false,
      textInputAction: TextInputAction.next,
      onChanged: switch (onChanged) {
        final changed? => (_) => changed(),
        null => null,
      },
    );
    if (onRemove == null) return field;
    return Row(
      children: [
        Expanded(child: field),
        FcIconButton(
          icon: FcIcon.delete,
          label: context.words.servicesValueRemove(name),
          onPressed: onRemove,
        ),
      ],
    );
  }
}
