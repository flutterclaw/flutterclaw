part of 'event.dart';

typedef _Decoder = HermesEvent Function(JsonMap json, String sessionId);

/// One entry per event name. Names that share a shape share a class.
final Map<String, _Decoder> _decoders = {
  // Turn
  'message.start': (p, _) => MessageStartEvent._(p),
  'message.delta': (p, _) => MessageDeltaEvent._(p),
  'message.interim': (p, _) => MessageInterimEvent._(p),
  'message.complete': (p, _) => MessageCompleteEvent._(p),
  'message.updated': (p, _) => MessageUpdatedEvent(p.integer('message_id')),
  'message.reaction': (p, _) => MessageReactionEvent._(p),
  'reaction': (p, _) => ReactionEvent(p.requireStr('kind')),
  'reasoning.delta': (p, _) => ReasoningDeltaEvent(p.requireStr('text')),
  'reasoning.available': (p, _) =>
      ReasoningAvailableEvent(p.requireStr('text')),
  'reasoning.started': (_, _) => const ReasoningStartedEvent(),
  'turn.finishing': (_, _) => const TurnFinishingEvent(),
  'thinking.delta': (p, _) => ThinkingEvent(p.requireStr('text')),
  'status.update': (p, _) => StatusUpdateEvent(
    kind: p.str('kind') ?? '',
    text: p.requireStr('text'),
    waitsFor: p.text('waits_for'),
    retryAt: p.epoch('retry_at'),
  ),
  'agent.step': (p, _) => AgentStepEvent(p.integer('iteration') ?? 0),
  'agent.print': (p, _) => AgentPrintEvent(p.requireStr('text')),
  'error': (p, _) => TurnErrorEvent._(p),
  'notice': (p, _) => NoticeEvent(p.requireStr('message')),
  'review.summary': (p, _) => ReviewSummaryEvent(p.requireStr('text')),
  'plugin.card': (p, _) => PluginCardEvent._(p),
  // Tools
  'tool.generating': (p, _) => ToolGeneratingEvent(p.requireStr('name')),
  'tool.start': (p, _) => ToolStartEvent._(p),
  'tool.progress': (p, _) => ToolProgressEvent._(p),
  'tool.complete': (p, _) => ToolCompleteEvent._(p),
  'tool.output_risk': (p, _) => ToolOutputRiskEvent._(p),
  'todo.updated': (p, _) => TodoUpdatedEvent._(p),
  'agent.terminal.output': (p, _) => TerminalOutputEvent(
    processId: p.requireStr('process_id'),
    chunk: p.str('chunk') ?? '',
  ),
  'terminal.close': (p, _) => TerminalCloseEvent(p.requireStr('process_id')),
  'browser.progress': (p, _) => BrowserProgressEvent(
    message: p.requireStr('message'),
    level: p.str('level') ?? 'info',
  ),
  // Session
  'session.info': (p, _) => SessionInfoEvent(HermesSessionInfo.fromJson(p)),
  'session.usage': (p, _) =>
      SessionUsageEvent(HermesUsage.fromJson({...?p.object('usage'), ...p})),
  'session.title': (p, s) => SessionTitleEvent(
    p.requireStr('title'),
    sessionId: s.isEmpty ? p.str('session_id') ?? '' : s,
  ),
  'session.updated': (p, _) => SessionUpdatedEvent(HermesMutation.fromJson(p)),
  'session.resume_progress': (p, _) => SessionResumeProgressEvent._(p),
  'session.reclaimed': (p, _) => SessionReclaimedEvent(
    sessionId: p.text('stored_session_id') ?? p.requireStr('session_id'),
    reason: p.str('reason') ?? '',
  ),
  'session.control.update': (p, _) => SessionControlEvent(
    HermesSessionControl.fromJson(p.requireObject('control')),
  ),
  'session.replay_gap': (p, _) => SessionReplayGapEvent(
    latestSequence: p.integer('latest_seq'),
    replayEpoch: p.text('replay_epoch'),
  ),
  'sessions.changed': (p, _) => SessionsChangedEvent._(p),
  // Prompts
  'approval.request': (p, s) =>
      ApprovalRequestEvent(ApprovalPrompt.fromJson(p, sessionId: s)),
  'approval.settled': (p, _) => PromptSettledEvent._(p),
  'approval.cancelled': (p, _) => ApprovalCancelledEvent(
    promptIds: p.strings('request_ids'),
    reason: p.str('reason') ?? '',
  ),
  'clarify.request': (p, s) =>
      ClarifyRequestEvent(ClarifyPrompt.fromJson(p, sessionId: s)),
  'clarify.settled': (p, _) => PromptSettledEvent._(p),
  'request.cancel': (p, _) => RequestCancelEvent(
    requestId: p.requireStr('id'),
    method: p.str('method') ?? '',
    reason: p.str('reason') ?? '',
  ),
  'connection.request': (p, _) => ConnectionRequestEvent._(p),
  'connection.update': (p, _) => ConnectionUpdateEvent._(p),
  'billing.step_up.verification': (p, _) => VerificationEvent._stepUp(p),
  'free_tier.challenge': (p, _) => VerificationEvent._freeTier(p),
  // Side work
  'background.complete': (p, _) =>
      SideTaskCompleteEvent._(SideTaskKind.background, p),
  'btw.complete': (p, _) => SideTaskCompleteEvent._(SideTaskKind.aside, p),
  'preview.restart.complete': (p, _) =>
      SideTaskCompleteEvent._(SideTaskKind.previewRestart, p),
  'preview.restart.progress': (p, _) => PreviewRestartProgressEvent(
    taskId: p.requireStr('task_id'),
    text: p.str('text') ?? '',
  ),
  'prompt.suggestion': (p, _) => PromptSuggestionEvent(
    text: p.requireStr('text'),
    turnId: p.text('turn_id'),
  ),
  for (final stage in SubagentStage.values)
    stage.wireName: (p, _) => SubagentEvent._(stage, p),
  'moa.reference': (p, _) => MixtureReferenceEvent._(p),
  'moa.aggregating': (p, _) =>
      MixturePhaseEvent(phase: 'aggregating', aggregator: p.text('aggregator')),
  'moa.progress': (p, _) => MixturePhaseEvent._(p),
  'moa.phase': (p, _) => MixturePhaseEvent._(p),
  // Machine
  'gateway.ready': (p, _) => GatewayReadyEvent(HermesReady.fromJson(p)),
  'setup.ready': (p, _) => SetupReadyEvent._(p),
  'onboarding.ended': (p, _) => OnboardingEndedEvent(
    sessionId: p.requireStr('stored_session_id'),
    outcome: p.str('outcome') ?? '',
  ),
  'provider.auth.changed': (p, _) => ProviderAuthChangedEvent._(p),
  'notification.show': (p, _) => NotificationShowEvent._(p),
  'notification.clear': (p, _) =>
      NotificationClearEvent(key: p.requireStr('key'), scope: p.text('scope')),
  'tip.show': (p, _) => TipShowEvent._(p),
  'projects.changed': (p, _) => ProjectsChangedEvent(p.strings('profiles')),
  'groups.changed': (p, _) => GroupsChangedEvent(p.strings('room_ids')),
  for (final topic in ChangeTopic.values)
    topic.wireName: (_, _) => ChangedEvent(topic),
  // Surfaces a phone does not draw, decoded so that they are not unknown
  'plugins.changed': (_, _) => const PluginsChangedEvent(),
  'skin.changed': (p, _) => SkinChangedEvent(p),
  'display.status': (p, _) =>
      DisplayEvent(DisplayChange.status, p.text('profile_key'), p),
  'display.lease': (p, _) =>
      DisplayEvent(DisplayChange.lease, p.text('profile_key'), p),
  'display.install.log': (p, _) =>
      DisplayEvent(DisplayChange.installLog, p.text('profile_key'), p),
  'display.install.done': (p, _) =>
      DisplayEvent(DisplayChange.installDone, p.text('profile_key'), p),
  'preview.open': (p, _) =>
      PreviewEvent(url: p.requireStr('url'), label: p.text('label')),
  'preview.close': (p, _) => PreviewEvent(url: p.text('url'), isOpen: false),
  'pane.reveal': (p, _) => PaneRevealEvent(p.requireStr('pane')),
  'voice.interrupted': (_, _) => const VoiceEvent(VoiceChange.interrupted),
  'voice.status': (p, _) =>
      VoiceEvent(VoiceChange.status, text: p.requireStr('state')),
  'voice.partial': (p, _) =>
      VoiceEvent(VoiceChange.partial, text: p.requireStr('text')),
  'voice.transcript': (p, _) =>
      VoiceEvent(VoiceChange.transcript, text: p.str('text')),
  'wake.detected': (p, _) => WakeDetectedEvent(
    phrase: p.requireStr('phrase'),
    profile: p.text('profile'),
    startsNewSession: p.flag('start_new_session'),
  ),
  'pet.changed': (p, _) => PetEvent('changed', p),
  'pet.generate.progress': (p, _) => PetEvent('generate', p),
  'pet.hatch.progress': (p, _) => PetEvent('hatch', p),
};
