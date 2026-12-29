import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/address.dart';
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

  Future<void> _addValue(BuildContext context) async {
    final words = context.words;
    final typed = await showFcPrompt(
      context,
      title: draft.isProgram
          ? words.servicesVariableAdd
          : words.servicesHeaderAdd,
      message: words.servicesValueName,
      hint: draft.isProgram ? 'API_KEY' : 'X-API-Key',
      confirm: words.appAdd,
    );
    final name = typed?.trim() ?? '';
    if (name.isEmpty || !context.mounted) return;
    if (!draft.canName(name)) {
      return showFcNotice(context, words.servicesValueBadName);
    }
    draft.add(name);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final program = draft.program;
    final hasValues = draft.values.isNotEmpty;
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
            footer: switch (draft) {
              ServiceDraft(isContainer: true) => words.servicesContainer,
              ServiceDraft(address: GoodAddress(isExposed: true)) =>
                words.servicesNotPrivate,
              _ => null,
            },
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
                  hint: draft.isKeySaved ? words.servicesKeySaved : null,
                  secret: true,
                  pasteButton: true,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => onChanged(),
                  onSubmitted: (_) => onDone(),
                ),
              ],
            ),
          FcSection(
            header: hasValues
                ? program == null
                      ? words.servicesHeaders
                      : words.servicesVariables
                : null,
            footer: hasValues
                ? program == null
                      ? words.servicesHeadersText
                      : words.servicesVariablesText
                : null,
            children: [
              for (final MapEntry(:key, :value) in draft.values.entries)
                VariableField(
                  key: ObjectKey(value),
                  name: key,
                  controller: value,
                  isSaved: draft.isSaved(key),
                  onChanged: onChanged,
                  onRemove: () {
                    draft.remove(key);
                    onChanged();
                  },
                ),
              FcButtonRow(
                label: program == null
                    ? words.servicesHeaderAdd
                    : words.servicesVariableAdd,
                icon: FcIcon.add,
                onPressed: () => unawaited(_addValue(context)),
              ),
            ],
          ),
          if (program != null) ProgramCard(program: program),
        ],
      ],
    );
  }
}
