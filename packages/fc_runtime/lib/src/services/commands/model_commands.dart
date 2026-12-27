import 'package:fc_llm/fc_llm.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/session.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands about the model and what it may do.
const List<SlashCommand> modelCommands = [
  SlashCommand(
    CommandInfo(
      name: 'model',
      description: 'Show or change the model of this conversation',
      arguments: '[model | reset] [--global]',
      category: 'Configuration',
    ),
    _model,
  ),
  SlashCommand(
    CommandInfo(
      name: 'reasoning',
      description: 'Show or change how much the model thinks',
      arguments: '[none | minimal | low | medium | high | xhigh | max | reset]',
      category: 'Configuration',
      aliases: ['think'],
    ),
    _reasoning,
  ),
  SlashCommand(
    CommandInfo(
      name: 'approvals',
      description: 'Show or change who approves risky actions',
      arguments: '[manual | smart | off]',
      category: 'Configuration',
      needsOwner: true,
    ),
    _approvals,
  ),
  SlashCommand(
    CommandInfo(
      name: 'yolo',
      description:
          'Turn questions before risky actions of this agent off or on',
      category: 'Configuration',
      needsOwner: true,
    ),
    _yolo,
  ),
];

/// The model a session uses now.
ModelRef? modelOf(CommandCall call) =>
    call.session.model ?? call.kernel.models.modelOf(call.agent);

ReasoningEffort? effortOf(CommandCall call) =>
    call.session.effort ?? call.agent.effort;

Future<CommandOutcome> _model(CommandCall call) async {
  final words = [...call.words];
  final isGlobal = words.remove('--global');
  words.remove('--session');
  if (words.isEmpty) return _models(call);
  if (words.length > 1) {
    return commandError('A model name has no spaces. Use /model to see them.');
  }
  if (isGlobal) {
    if (call.refusalUnlessOwner case final refusal?) return refusal;
  }
  if (const {'reset', 'default'}.contains(words.single.toLowerCase())) {
    await call.mutate(const ChangeModel(null));
    return CommandReply('Back to ${call.kernel.models.modelOf(call.agent)}.');
  }
  final available = await _available(call);
  final (ref, problem) = _find(call, words.single, available);
  if (ref == null) return commandError(problem);
  if (isGlobal) await call.kernel.models.setDefault(ref);
  await call.mutate(ChangeModel(ref));
  return CommandReply(
    isGlobal ? 'Default model: $ref' : 'Model of this conversation: $ref',
  );
}

Future<CommandOutcome> _models(CommandCall call) async {
  final available = await _available(call);
  const shown = 40;
  return CommandReply(
    [
      'Model: ${modelOf(call) ?? 'none'}',
      if (available.isNotEmpty) '',
      for (final model in available.take(shown)) '$model',
      if (available.length > shown)
        'and ${available.length - shown} more; the app has the full list.',
      '',
      'Change it with /model <name>.',
    ].join('\n'),
  );
}

Future<List<ModelRef>> _available(CommandCall call) async {
  final models = <ModelRef>[];
  for (final provider in call.kernel.models.providers) {
    if (!provider.isConfigured) continue;
    try {
      for (final model in await call.kernel.models.modelsOf(provider.id)) {
        models.add(model.ref);
      }
    } on LlmException {
      // A provider that cannot be reached right now still accepts models by
      // their full name.
      continue;
    }
  }
  return models;
}

/// Never guesses: a mistyped name must not become the model of the session.
(ModelRef?, String) _find(
  CommandCall call,
  String name,
  List<ModelRef> available,
) {
  final lower = name.toLowerCase();
  final exact = [
    for (final ref in available)
      if ('$ref'.toLowerCase() == lower || ref.model.toLowerCase() == lower)
        ref,
  ];
  if (exact.length == 1) return (exact.single, '');
  final written = ModelRef.tryParse(name);
  final isListed = available.any((ref) => ref.provider == written?.provider);
  final isConfigured = call.kernel.models.providers.any(
    (provider) => provider.id == written?.provider && provider.isConfigured,
  );
  if (exact.isEmpty && written != null && isConfigured && !isListed) {
    return (written, '');
  }
  final similar = exact.isNotEmpty
      ? exact
      : [
          for (final ref in available)
            if ('$ref'.toLowerCase().contains(lower)) ref,
        ];
  if (similar.length == 1) return (similar.single, '');
  return (
    null,
    similar.isEmpty
        ? 'There is no model "$name". Use /model to see them.'
        : 'Which one? ${similar.take(10).join(', ')}',
  );
}

Future<CommandOutcome> _reasoning(CommandCall call) async {
  final verb = call.verb;
  if (verb.isEmpty) {
    return CommandReply('Reasoning: ${effortOf(call)?.name ?? 'default'}');
  }
  if (verb == 'reset' || verb == 'default') {
    await call.mutate(const ChangeEffort(null));
    return const CommandReply('Reasoning: default');
  }
  // OpenClaw knows only on and off.
  final effort = switch (verb) {
    'on' => ReasoningEffort.medium,
    'off' => ReasoningEffort.none,
    _ => ReasoningEffort.values.asNameMap()[verb],
  };
  if (effort == null) {
    return commandError(
      'Use one of ${ReasoningEffort.values.map((e) => e.name).join(', ')}.',
    );
  }
  await call.mutate(ChangeEffort(effort));
  final model = modelOf(call);
  final efforts = model == null
      ? const <ReasoningEffort>[]
      : call.kernel.models.info(model).efforts;
  return CommandReply(
    efforts.isEmpty || efforts.contains(effort)
        ? 'Reasoning: ${effort.name}'
        : 'Reasoning: ${effort.name}. $model uses the nearest level it has.',
  );
}

const Map<ApprovalMode, String> _approvalText = {
  ApprovalMode.manual: 'asks you before risky actions',
  ApprovalMode.smart:
      'lets a second model approve harmless actions and asks you about the '
      'rest',
  ApprovalMode.off: 'does not ask before risky actions',
};

Future<CommandOutcome> _approvals(CommandCall call) async {
  if (call.verb.isEmpty) return _approvalReply(call.agent);
  final mode = ApprovalMode.values.asNameMap()[call.verb];
  if (mode == null) return commandError('Use manual, smart or off.');
  return _setApprovals(call, mode);
}

Future<CommandOutcome> _yolo(CommandCall call) {
  // On the way back, never to "off", whatever the default is.
  final normal = call.kernel.setting('approvals.mode', 'manual') == 'smart'
      ? ApprovalMode.smart
      : ApprovalMode.manual;
  return _setApprovals(
    call,
    call.agent.approvalMode == ApprovalMode.off ? normal : ApprovalMode.off,
  );
}

Future<CommandOutcome> _setApprovals(
  CommandCall call,
  ApprovalMode mode,
) async => _approvalReply(
  await call.kernel.agents.save(call.agent.copyWith(approvalMode: mode)),
);

CommandReply _approvalReply(AgentProfile agent) => CommandReply(
  '${agent.name} ${_approvalText[agent.approvalMode]} '
  '(${agent.approvalMode.name}).',
);

/// Used tokens and their share of the window, as in `12,300 of 200,000 (6%)`.
String contextLine(CommandCall call) {
  final used = call.session.contextTokens;
  final model = modelOf(call);
  if (model == null) return grouped(used);
  final window = call.kernel.models.info(model).contextWindow;
  return '${grouped(used)} of ${grouped(window)} '
      '(${(used * 100 / window).round()}%)';
}
