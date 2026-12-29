import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// The value of one variable of a program. All of them are treated as secrets:
/// only the program knows which of them are.
class VariableField extends StatelessWidget {
  const VariableField({
    required this.name,
    required this.controller,
    this.isSaved = false,
    super.key,
  });

  final String name;
  final TextEditingController controller;

  /// Whether there is a value already, which stays when the field is empty.
  final bool isSaved;

  @override
  Widget build(BuildContext context) => FcFieldRow(
    label: name,
    controller: controller,
    hint: isSaved
        ? context.words.servicesKeySaved
        : context.words.servicesVariableMissing,
    secret: true,
    pasteButton: true,
    autocorrect: false,
    textInputAction: TextInputAction.next,
  );
}
