import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/principal.dart';
import '../../api/voice_call.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../parts.dart';
import '../system_prompt.dart';
import '../turn.dart';
import 'call_choice.dart';
import 'call_exchange.dart';
import 'call_prompt.dart';
import 'local_call.dart';

/// Makes calls and holds the one that runs.
final class LocalCalls implements VoiceCallService {
  LocalCalls(this._kernel);

  final Kernel _kernel;
  LocalCall? _current;

  /// The attempt that is being made. A later one replaces it.
  CancelToken? _calling;
  bool _isClosed = false;

  @override
  List<String> get providers => callProviders(_kernel);

  @override
  List<LiveModel> get models => [
    for (final provider in providers) ..._kernel.llm.liveModels(provider),
  ];

  @override
  List<String> get voices =>
      {for (final model in models) ...model.voices}.toList();

  @override
  VoiceCall? find(String id) => switch (_current) {
    final call? when call.id == id => call,
    _ => null,
  };

  /// The models that can hold a call there, the first one to try first.
  List<LiveModel> _modelsIn(String? sessionId, String? agentId) {
    final sessions = _kernel.store.sessions;
    final session = sessionId == null
        ? null
        : sessions.find(sessions.resolve(sessionId));
    final id = session?.agentId ?? agentId;
    final agent = id == null ? null : _kernel.agents.find(id);
    if (agent == null) return const [];
    return callModelsFor(
      _kernel,
      session == null
          ? _kernel.models.modelOf(agent)
          : modelsFor(_kernel, session, agent).firstOrNull,
    );
  }

  @override
  List<String> voicesFor({String? sessionId, String? agentId}) =>
      {for (final model in _modelsIn(sessionId, agentId)) ...model.voices}
          .toList();

  @override
  CallOffer? offerFor({String? sessionId, String? agentId}) {
    final model = _modelsIn(sessionId, agentId).firstOrNull;
    if (model == null) return null;
    final provider = model.ref.provider;
    return CallOffer(
      model: model.ref,
      modelName: model.name,
      providerName:
          _kernel.models.providers
              .where((view) => view.id == provider)
              .firstOrNull
              ?.name ??
          provider,
    );
  }

  @override
  Future<VoiceCall> start(
    String sessionId, {
    required Principal by,
    String? language,
  }) async {
    final cancel = CancelToken();
    _calling?.cancel('Another call begins.');
    _calling = cancel;
    if (_isClosed) cancel.cancel('The app is closing.');
    await _current?.end();
    final sessions = _kernel.store.sessions;
    final session = sessions.require(sessions.resolve(sessionId));
    final agent = requireAgent(_kernel, session.agentId);
    final own = modelsFor(_kernel, session, agent).firstOrNull;
    final models = callModelsFor(_kernel, own);
    if (models.isEmpty) {
      throw const LlmException(
        LlmFailure.notConfigured,
        'No connected account can hold a voice call.',
      );
    }
    // The same that the turns of this session use, so nothing is frozen anew.
    final frozen = freezePrompt(
      _kernel,
      session: session,
      agent: agent,
      by: by,
      model: own ?? models.first.ref,
    );
    final voice = _kernel.setting('voice_call.voice', '').trim();
    final live = await _kernel.llm.openLive(
      LiveRequest(
        models: [for (final model in models) model.ref],
        system: '${frozen.system.full}\n\n$callNote',
        tools: frozen.tools,
        history: () => callHistory(
          _kernel.store.messages.history(sessions.resolve(sessionId)),
        ),
        voice: voice.isEmpty ? null : voice,
        language: language,
        cancel: cancel,
      ),
    );
    if (cancel.isCancelled) {
      await live.close();
      throw LlmException(
        LlmFailure.cancelled,
        cancel.reason ?? 'The call was cancelled.',
      );
    }
    late final LocalCall call;
    return _current = call = LocalCall(
      _kernel,
      live,
      id: _kernel.randomId(12),
      sessionId: session.id,
      by: by,
      onEnd: () {
        if (identical(_current, call)) _current = null;
      },
    );
  }

  /// The part [turn] has in the call of its session, if there is one.
  CallExchange? join(Turn turn) => switch (_current) {
    final call? when call.sessionId == turn.sessionId => call.join(turn),
    _ => null,
  };

  /// Hangs up and takes no more calls.
  Future<void> close() async {
    _isClosed = true;
    _calling?.cancel('The app is closing.');
    await _current?.end();
  }
}
