import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/session.dart';
import '../models/consent.dart';
import 'slash_command.dart';

/// Commands about the model and what it may do.
List<SlashCommand> modelCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'model',
      description: say('Show or change the model of this chat'),
      arguments: say('[model | reset] [--global] [--exact]'),
      category: 'Configuration',
    ),
    _model,
  ),
  SlashCommand(
    CommandInfo(
      name: 'reasoning',
      description: say('Show or change how much the model thinks'),
      arguments: '[none | minimal | low | medium | high | xhigh | max | reset]',
      category: 'Configuration',
      aliases: ['think'],
    ),
    _reasoning,
  ),
  SlashCommand(
    CommandInfo(
      name: 'approvals',
      description: say(
        'Show or change when the agent asks before risky actions',
      ),
      arguments: '[manual | smart | off]',
      category: 'Configuration',
      needsOwner: true,
    ),
    _approvals,
  ),
  SlashCommand(
    CommandInfo(
      name: 'yolo',
      description: say('Turn the questions before risky actions off or on'),
      arguments: '[on | off]',
      category: 'Configuration',
      aliases: const ['unsafe'],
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
  final isExact = words.remove('--exact');
  final isAgreed = words.remove('--yes');
  if (words.isEmpty) return _models(call);
  if (words.length > 1) {
    return commandError(
      call.say(
        'The name of a model has no spaces. Use /model to see the models.',
      ),
    );
  }
  if (isGlobal) {
    if (call.refusalUnlessOwner case final refusal?) return refusal;
  }
  if (const {'reset', 'default'}.contains(words.single.toLowerCase())) {
    await call.mutate(const ChangeModel(null));
    return CommandReply(
      modelLine(call, call.kernel.models.modelOf(call.agent)),
    );
  }
  final available = await _available(call);
  final (ref, problem) = _find(call, words.single, available, isExact: isExact);
  if (ref == null) return commandError(problem);
  final consent = isAgreed || ref == modelOf(call) && !isGlobal
      ? null
      : consentFor(call.kernel.models.info(ref), call.say);
  if (consent != null) {
    final command = [
      '/model $ref',
      if (isExact) '--exact',
      if (isGlobal) '--global',
      '--yes',
    ].join(' ');
    return CommandReply(
      [
        consent,
        call.say('To use it all the same, send: {command}', {
          'command': command,
        }),
      ].join('\n'),
    );
  }
  if (isGlobal) await call.kernel.models.setDefault(ref);
  await call.mutate(ChangeModel(ref));
  final provider = call.kernel.models.providers
      .where((provider) => provider.id == ref.provider)
      .firstOrNull;
  return CommandReply(
    [
      if (isGlobal)
        call.say('Default model: {model}', {'model': ref})
      else
        call.say('Model of this chat: {model}', {'model': ref}),
      if (provider != null && !available.contains(ref))
        call.say(
          '{company} does not list it. With a mistake in the name, it cannot '
          'answer.',
          {'company': provider.name},
        ),
    ].join('\n'),
  );
}

Future<CommandOutcome> _models(CommandCall call) async {
  final available = await _available(call);
  const shown = 40;
  return CommandReply(
    [
      modelLine(call, modelOf(call)),
      if (available.isNotEmpty) '',
      for (final model in available.take(shown)) '$model',
      if (available.length > shown)
        call.say('And {count} more. The app has the whole list.', {
          'count': available.length - shown,
        }),
      '',
      call.say('Change it with /model <name>.'),
    ].join('\n'),
  );
}

String modelLine(CommandCall call, ModelRef? model) => model == null
    ? call.say('No model is chosen.')
    : call.say('Model: {model}', {'model': model});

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

/// Never guesses: a mistyped name must not become the model of the session. One
/// that its company does not list is only taken with [isExact].
(ModelRef?, String) _find(
  CommandCall call,
  String name,
  List<ModelRef> available, {
  required bool isExact,
}) {
  final lower = name.toLowerCase();
  final exact = [
    for (final ref in available)
      if ('$ref'.toLowerCase() == lower || ref.model.toLowerCase() == lower)
        ref,
  ];
  if (exact.length == 1) return (exact.single, '');
  final written = ModelRef.tryParse(name);
  final isConfigured = call.kernel.models.providers.any(
    (provider) => provider.id == written?.provider && provider.isConfigured,
  );
  final isListed = available.any((ref) => ref.provider == written?.provider);
  if (exact.isEmpty && written != null && isConfigured && !isListed) {
    return (written, '');
  }
  final company = modelOf(call)?.provider;
  if (exact.isEmpty && isExact) {
    if (written != null && isConfigured) return (written, '');
    if (company != null) return (ModelRef(company, name), '');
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
    [
      if (similar.isEmpty)
        call.say('There is no model “{name}”. Use /model to see the models.', {
          'name': name,
        })
      else
        call.say('Which one? {names}', {'names': similar.take(10).join(', ')}),
      if (exact.isEmpty)
        call.say('To use this name although no list has it: {command}', {
          'command': '/model $name --exact',
        }),
    ].join('\n'),
  );
}

Future<CommandOutcome> _reasoning(CommandCall call) async {
  final verb = call.verb;
  if (verb.isEmpty) {
    return CommandReply(effortLine(call, effortOf(call)));
  }
  if (verb == 'reset' || verb == 'default') {
    await call.mutate(const ChangeEffort(null));
    return CommandReply(effortLine(call, null));
  }
  // OpenClaw knows only on and off.
  final effort = switch (verb) {
    'on' => ReasoningEffort.medium,
    'off' => ReasoningEffort.none,
    _ => ReasoningEffort.values.asNameMap()[verb],
  };
  if (effort == null) {
    return commandError(
      call.say('Use one of these: {names}', {
        'names': ReasoningEffort.values.map((e) => e.name).join(', '),
      }),
    );
  }
  await call.mutate(ChangeEffort(effort));
  final model = modelOf(call);
  final efforts = model == null
      ? const <ReasoningEffort>[]
      : call.kernel.models.info(model).efforts;
  return CommandReply(
    efforts.isEmpty || efforts.contains(effort)
        ? effortLine(call, effort)
        : [
            effortLine(call, effort),
            call.say('{model} uses the nearest level it has.', {
              'model': model!,
            }),
          ].join('\n'),
  );
}

String effortLine(CommandCall call, ReasoningEffort? effort) {
  if (effort != null) {
    return call.say('Thinking: {level}', {'level': effort.name});
  }
  final model = modelOf(call);
  final used = model == null
      ? null
      : gentlerEffort(call.kernel.models.info(model));
  return used == null
      ? call.say('Thinking: as the model does it by default')
      : call.say('Thinking: automatic, now {level}', {'level': used.name});
}

Future<CommandOutcome> _approvals(CommandCall call) async {
  if (call.verb.isEmpty) return _approvalReply(call, call.agent);
  final mode = ApprovalMode.values.asNameMap()[call.verb];
  if (mode == null) {
    return commandError(
      call.say('Use one of these: {names}', {'names': 'manual, smart, off'}),
    );
  }
  return _setApprovals(call, mode);
}

Future<CommandOutcome> _yolo(CommandCall call) {
  // On the way back, never to "off", whatever the default is.
  final normal = call.kernel.setting('approvals.mode', 'manual') == 'smart'
      ? ApprovalMode.smart
      : ApprovalMode.manual;
  final wanted = switch (call.arguments.trim().toLowerCase()) {
    'on' => true,
    'off' => false,
    _ => null,
  };
  final isOn = call.agent.approvalMode == ApprovalMode.off;
  // Nothing else may turn the questions off: that reaches further than the chat
  // it is written in, so somebody has to read it first.
  if (wanted == null && !isOn) {
    final now = _approvalReply(call, call.agent).text;
    final how = call.say(
      '/yolo on turns these questions off in all chats, messengers and routines '
      'of {name}.',
      {'name': call.agent.name},
    );
    return Future.value(CommandReply('$now\n$how'));
  }
  if (wanted == null || wanted == isOn) {
    return Future.value(_approvalReply(call, call.agent));
  }
  return _setApprovals(call, wanted ? ApprovalMode.off : normal);
}

Future<CommandOutcome> _setApprovals(
  CommandCall call,
  ApprovalMode mode,
) async => _approvalReply(
  call,
  await call.kernel.agents.save(call.agent.copyWith(approvalMode: mode)),
);

CommandReply _approvalReply(CommandCall call, AgentProfile agent) {
  final name = {'name': agent.name};
  return CommandReply(switch (agent.approvalMode) {
    ApprovalMode.manual => call.say(
      '{name} asks you before risky actions (manual).',
      name,
    ),
    ApprovalMode.smart => call.say(
      '{name} lets a second model allow harmless actions, and asks you about '
      'the rest (smart).',
      name,
    ),
    ApprovalMode.off => [
      call.say('{name} does not ask before risky actions (off).', name),
      call.say(
        'This holds in all its chats, messengers and routines, until you write '
        '/yolo off or change it in the app under “When it asks”.',
      ),
    ].join(' '),
  });
}

/// Used tokens and their share of the window, as in
/// `Context: 12,300 of 200,000 (6%)`.
String contextLine(CommandCall call) {
  final used = call.session.contextTokens;
  final model = modelOf(call);
  if (model == null) return call.say('Context: {used}', {'used': used});
  final window = call.kernel.models.info(model).contextWindow;
  return call.say('Context: {used} of {all} ({percent}%)', {
    'used': used,
    'all': window,
    'percent': (used * 100 / window).round(),
  });
}
