import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_actions.dart';
import 'service_words.dart';

/// What the user can change about a service that is a program, and what the
/// program says.
class ProgramSettings extends ConsumerStatefulWidget {
  const ProgramSettings({required this.service, super.key});

  final McpServer service;

  @override
  ConsumerState<ProgramSettings> createState() => _ProgramSettingsState();
}

class _ProgramSettingsState extends ConsumerState<ProgramSettings>
    with Acting<ProgramSettings> {
  Services get _services => ref.read(thisPhoneProvider).services;

  Future<void> _enter(String name) async {
    final words = context.words;
    final typed = await showFcPrompt(
      context,
      title: name,
      message: words.servicesVariablesText,
      confirm: words.appSave,
      secret: true,
    );
    final value = typed?.trim() ?? '';
    if (value.isEmpty || !mounted) return;
    await act(
      () => _services.saveProgram(
        serviceNow(_services, widget.service),
        values: {name: value},
      ),
      key: name,
      say: (trouble) => words.serviceTrouble(trouble, secrets: [value]),
    );
  }

  /// Lets it use the files of the agent, or of none.
  void _open(String? agentId) {
    final now = serviceNow(_services, widget.service);
    final program = now.program!;
    if (program.workspaceOf == agentId) return;
    unawaited(
      act(
        () => _services.saveProgram(
          now.copyWith(program: program.copyWith(workspaceOf: () => agentId)),
        ),
        key: 'files',
        say: context.words.serviceTrouble,
      ),
    );
  }

  void _showOutput() => unawaited(
    showFcSheet<void>(
      context,
      title: context.words.servicesOutput,
      initial: 0.9,
      builder: (context) => Loaded<String>(
        load: () => _services.outputOf(widget.service.name),
        builder: (context, output, _) => _Output(output),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final program = widget.service.program!;
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final names = [...program.variables]..sort();
    final chosen = agents
        .where((agent) => agent.id == program.workspaceOf)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (names.isNotEmpty)
          FcSection(
            header: words.servicesVariables,
            footer: words.servicesVariablesText,
            children: [
              for (final name in names)
                FcRow(
                  title: name,
                  value: program.missing.contains(name)
                      ? words.servicesVariableMissing
                      : words.servicesKeySaved,
                  busy: isBusy(name),
                  onTap: () => unawaited(_enter(name)),
                ),
            ],
          ),
        FcSection(
          header: words.servicesFiles,
          footer: chosen == null
              ? words.servicesRunCannot
              : words.servicesFilesText(ShellExecutor.workspacePath),
          children: [
            FcCheckRow.single(
              title: words.servicesFilesNone,
              selected: chosen == null,
              onTap: isBusy('files') ? null : () => _open(null),
            ),
            for (final agent in agents)
              FcCheckRow.single(
                title: words.servicesFilesOf(agent.name),
                selected: agent.id == chosen?.id,
                onTap: isBusy('files') ? null : () => _open(agent.id),
              ),
          ],
        ),
        FcSection(
          children: [
            FcRow(
              icon: FcIcon.terminal,
              title: words.servicesOutput,
              onTap: _showOutput,
            ),
          ],
        ),
      ],
    );
  }
}

class _Output extends StatelessWidget {
  const _Output(this.output);

  final String output;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // The end is what counts.
    reverse: true,
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      FcSpace.x2,
      FcWidth.of(context).margin,
      FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
    ),
    child: output.isEmpty
        ? WholeWords(
            context.words.servicesOutputEmpty,
            style: context.type.callout,
          )
        : FcWell(
            child: NaturalText(
              context.words.revealed(output),
              style: context.type.code,
            ),
          ),
  );
}
