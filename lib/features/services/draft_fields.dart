import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'program_card.dart';
import 'service_draft.dart';
import 'service_names.dart';
import 'variable_field.dart';

/// The fields of one service that is about to be added, and what will run when
/// it is a program.
class DraftFields extends StatelessWidget {
  const DraftFields({
    required this.draft,
    required this.isOneOfMany,
    required this.isTaken,
    required this.onChanged,
    required this.onDone,
    super.key,
  });

  final ServiceDraft draft;

  /// Then each can be left out.
  final bool isOneOfMany;

  /// Whether another service has the name.
  final bool isTaken;
  final VoidCallback onChanged;

  /// The last field was left with the key of the keyboard for it.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final program = draft.program;
    final suggestion = draft.suggestion;
    final title = suggestion.isEmpty
        ? words.servicesNameHint
        : serviceTitle(suggestion);
    final isOpen = draft.isComplete && (!isOneOfMany || draft.isWanted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isOneOfMany)
          FcSection(
            header: title,
            footer: draft.isContainer ? words.servicesContainer : null,
            children: [
              FcSwitchRow(
                title: words.servicesInclude,
                subtitle: program == null ? draft.wish.url : null,
                value: isOpen,
                onChanged: draft.isComplete
                    ? (isOn) {
                        draft.isWanted = isOn;
                        onChanged();
                      }
                    : null,
              ),
            ],
          ),
        if (!isOneOfMany || isOpen) ...[
          FcSection(
            footer: draft.wish.hasOtherHeaders ? words.servicesHeaders : null,
            children: [
              FcFieldRow(
                label: words.servicesName,
                controller: draft.name,
                hint: title,
                error: isTaken ? words.servicesNameTaken : null,
                textInputAction: TextInputAction.next,
                onChanged: (_) => onChanged(),
              ),
            ],
          ),
          if (program == null)
            FcSection(
              footer: words.servicesKeyHelp,
              children: [
                FcFieldRow(
                  label: words.servicesKey,
                  controller: draft.key,
                  secret: true,
                  pasteButton: true,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => onChanged(),
                  onSubmitted: (_) => onDone(),
                ),
              ],
            )
          else ...[
            if (draft.values.isNotEmpty)
              FcSection(
                header: words.servicesVariables,
                footer: words.servicesVariablesText,
                children: [
                  for (final MapEntry(:key, :value) in draft.values.entries)
                    VariableField(name: key, controller: value),
                ],
              ),
            ProgramCard(program: program),
          ],
        ],
      ],
    );
  }
}
