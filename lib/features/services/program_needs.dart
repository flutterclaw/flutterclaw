import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'linux_first.dart';
import 'program_card.dart';
import 'service_words.dart';
import 'variable_field.dart';

/// What the user has to do before the program of a service can run: allow it,
/// and install Linux.
class ProgramNeeds extends ConsumerStatefulWidget {
  const ProgramNeeds({required this.service, super.key});

  final McpServer service;

  @override
  ConsumerState<ProgramNeeds> createState() => _ProgramNeedsState();
}

class _ProgramNeedsState extends ConsumerState<ProgramNeeds>
    with Acting<ProgramNeeds> {
  final Map<String, TextEditingController> _values = {};

  McpProgram get _program => widget.service.program!;

  @override
  void dispose() {
    for (final value in _values.values) {
      value.dispose();
    }
    super.dispose();
  }

  void _allow() => unawaited(
    act(
      () => ref
          .read(thisPhoneProvider)
          .services
          .saveProgram(
            widget.service.copyWith(isEnabled: true),
            values: {
              for (final MapEntry(:key, :value) in _values.entries)
                if (value.text.trim().isNotEmpty) key: value.text.trim(),
            },
          ),
      say: (trouble) => context.words.serviceTrouble(
        trouble,
        secrets: [for (final value in _values.values) value.text],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => switch (widget.service.state) {
    McpConnectionState.needsConsent => _consent(context),
    McpConnectionState.needsLinux => const LinuxFirst(),
    _ => const SizedBox.shrink(),
  };

  Widget _consent(BuildContext context) {
    final words = context.words;
    final isContainer = McpProgramKind.of(_program).isContainer;
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final names = [..._program.variables]..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Inset(
          top: FcSpace.x4,
          child: FcCard(
            tone: isContainer ? FcTone.danger : FcTone.needsYou,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: WholeWords(
                    isContainer
                        ? words.servicesProgramFailed
                        : words.servicesConsent,
                    style: context.type.headline,
                  ),
                ),
                const SizedBox(height: FcSpace.x1),
                WholeWords(
                  isContainer
                      ? words.servicesContainer
                      : words.servicesConsentText,
                  style: context.type.callout,
                ),
              ],
            ),
          ),
        ),
        ProgramCard(
          program: _program,
          agentName: agents
              .where((agent) => agent.id == _program.workspaceOf)
              .firstOrNull
              ?.name,
        ),
        if (names.isNotEmpty)
          FcSection(
            header: words.servicesVariables,
            footer: words.servicesVariablesText,
            children: [
              for (final name in names)
                VariableField(
                  name: name,
                  controller: _values[name] ??= TextEditingController(),
                  isSaved:
                      widget.service.hasCredential &&
                      !_program.missing.contains(name),
                ),
            ],
          ),
        if (!isContainer)
          Inset(
            top: FcSpace.x4,
            child: FcButton(
              label: words.servicesAllow,
              size: FcButtonSize.large,
              expand: true,
              busy: isBusy(),
              onPressed: _allow,
            ),
          ),
      ],
    );
  }
}
