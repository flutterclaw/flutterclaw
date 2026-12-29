import 'dart:async';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/voice_calls.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

/// The connection, the turns and the bookkeeping are next to the agent. Only
/// sound and words cross over.
final class NodeVoiceCalls implements VoiceCalls {
  NodeVoiceCalls(this._link);

  final NodeLink _link;

  final Mirror<CallSetup> _setup = Mirror(
    const CallSetup(),
    _setups,
    isWorthTelling: (before, after) => before != after,
  );

  Iterable<Mirror<Object?>> get mirrors => [_setup];

  @override
  Live<CallSetup> get setup => _setup.live;

  static Stream<CallSetup> _setups(LocalNode node) =>
      mirrored(() => _read(node.runtime), [
        catalogChanges(node, const {Catalog.models, Catalog.config}),
      ]);

  static CallSetup _read(ClawRuntime runtime) {
    String of(String key) =>
        '${runtime.config.value('voice_call.$key') ?? ''}'.trim();
    final (provider, model, voice) = (of('provider'), of('model'), of('voice'));
    final chosen = provider.isEmpty
        ? CallChoice.automatic
        : CallChoice(provider);
    return CallSetup(
      chosen: chosen,
      providers: runtime.calls.providers,
      models: [
        for (final model in runtime.calls.models)
          if (chosen == CallChoice.automatic || chosen.id == model.ref.provider)
            (
              provider: model.ref.provider,
              id: model.ref.model,
              name: model.name,
            ),
      ],
      model: model.isEmpty ? null : model,
      voices: runtime.calls.voices,
      voice: voice.isEmpty ? null : voice,
    );
  }

  @override
  Future<void> choose(CallChoice choice) => _link.change(_choosing(choice.id));

  static Future<void> Function(LocalNode node) _choosing(String id) =>
      (node) async {
        final config = node.runtime.config;
        final provider = id == CallChoice.automatic.id ? null : id;
        final isOther = config.value('voice_call.provider') != provider;
        await config.patch({
          'voice_call': {
            'provider': provider,
            // The model belongs to the company that was chosen before.
            if (isOther) 'model': null,
          },
        });
      };

  @override
  Future<void> chooseModel(String? id) => _link.change(_callingWith(id));

  static Future<void> Function(LocalNode node) _callingWith(String? id) =>
      (node) => node.runtime.config.patch({
        'voice_call': {'model': id},
      });

  @override
  Future<void> chooseVoice(String? name) => _link.change(_speakingAs(name));

  static Future<void> Function(LocalNode node) _speakingAs(String? name) =>
      (node) => node.runtime.config.patch({
        'voice_call': {'voice': name},
      });

  @override
  Future<bool> canCall({required String agentId, String? chatId}) =>
      _link.read(_asking(agentId, chatId));

  static bool Function(LocalNode node) _asking(
    String agentId,
    String? chatId,
  ) =>
      (node) =>
          node.runtime.calls.offerFor(sessionId: chatId, agentId: agentId) !=
          null;

  @override
  Future<PhoneCall> start({
    required String agentId,
    String? chatId,
    String? language,
  }) async {
    final events = StreamController<CallEvent>();
    final began = Completer<_Began>();
    late final StreamSubscription<Object> source;
    source = _link
        .watch(_calling(agentId, chatId, language))
        .listen(
          (event) => switch (event) {
            CallEvent() => events.add(event),
            _Began() => began.complete(event),
            _ => null,
          },
          onError: (Object error, StackTrace stack) {
            began.isCompleted
                ? events.addError(error, stack)
                : began.completeError(error, stack);
          },
          onDone: () {
            if (!began.isCompleted) {
              began.completeError(const Trouble(TroubleKind.broken));
            }
            unawaited(events.close());
          },
        );
    return _NodeCall(_link, await began.future, events.stream, source);
  }

  /// Emits a [_Began] and then what happens in the call.
  static Stream<Object> Function(LocalNode node) _calling(
    String agentId,
    String? chatId,
    String? language,
  ) => (node) async* {
    final ClawRuntime(:calls, :sessions, :agents) = node.runtime;
    final known = chatId == null
        ? null
        : sessions.find(sessions.resolve(chatId))?.id;
    final session =
        known ??
        (await sessions.create(
          NewSession(
            requestId: newUuidHex(),
            agentId: agents.find(agentId)?.id,
          ),
          by: Principal.owner,
        )).id;
    VoiceCall? call;
    var hasWords = false;
    try {
      call = await calls.start(
        session,
        by: Principal.owner,
        language: language,
      );
      yield _Began(call.id, session);
      if (known == null) {
        // An agent that is new to the user speaks first, and that stays.
        hasWords =
            await node.runtime.prompts.beginFirstConversation(
              sessions.find(session)!.agentId,
              sessionId: session,
            ) !=
            null;
      }
      yield* call.events.map((event) {
        hasWords |= event is CallHeard;
        return event;
      });
    } finally {
      await call?.end();
      // What was heard last may still be on its way into the chat.
      if (known == null && !hasWords) await _forgetEmpty(sessions, session);
    }
  };

  /// Nobody said anything, so there is no chat.
  static Future<void> _forgetEmpty(SessionService sessions, String id) async {
    final session = sessions.find(id);
    if (session == null || session.messageCount > 0) return;
    try {
      await sessions.mutate(
        SessionMutation(
          sessionId: id,
          requestId: newUuidHex(),
          change: const DeleteSession(),
          expectedRevision: session.revision,
          expectedGeneration: session.generation,
        ),
        by: Principal.owner,
      );
    } on RuntimeRefusal {
      // Something was written into it in the meantime.
    }
  }
}

final class _Began {
  const _Began(this.callId, this.chatId);

  final String callId;
  final String chatId;
}

final class _NodeCall implements PhoneCall {
  _NodeCall(this._link, this._began, this.events, this._source);

  final NodeLink _link;
  final _Began _began;
  final StreamSubscription<Object> _source;

  @override
  final Stream<CallEvent> events;

  @override
  String get chatId => _began.chatId;

  // A call that is over is told by the end of its events.

  @override
  void hear(Uint8List pcm) => _link.read(_hearing(_began.callId, pcm)).ignore();

  static void Function(LocalNode node) _hearing(String id, Uint8List pcm) =>
      (node) => node.runtime.calls.find(id)?.hear(pcm);

  @override
  void mute() => _link.read(_muting(_began.callId)).ignore();

  static void Function(LocalNode node) _muting(String id) =>
      (node) => node.runtime.calls.find(id)?.mute();

  @override
  void hush() => _link.read(_hushing(_began.callId)).ignore();

  static void Function(LocalNode node) _hushing(String id) =>
      (node) => node.runtime.calls.find(id)?.hush();

  @override
  Future<void> end() => _source.cancel();
}
