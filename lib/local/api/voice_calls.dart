import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show CallEvent;

export 'package:fc_runtime/fc_runtime.dart'
    show
        CallEvent,
        CallHeard,
        CallHushed,
        CallPhase,
        CallSaid,
        CallSound,
        CallStep;

/// Talking with an agent of this phone over an open connection, in which a model
/// itself hears and speaks.
abstract interface class VoiceCalls {
  Live<CallSetup> get setup;

  Future<void> choose(CallChoice choice);

  /// The [CallModel.id] of one of [CallSetup.models]. Null for the best one.
  Future<void> chooseModel(String? id);

  /// Null leaves it to the company.
  Future<void> chooseVoice(String? name);

  /// Whether an account can hold a call with this agent, and the user wants it.
  Future<bool> canCall({required String agentId, String? chatId});

  /// Calls the agent, in the chat [chatId] or in a new one when there is no such
  /// chat. [language] is what is mostly spoken, such as `de-DE`.
  Future<PhoneCall> start({
    required String agentId,
    String? chatId,
    String? language,
  });
}

/// A call that runs.
abstract interface class PhoneCall {
  /// Where it is written down.
  String get chatId;

  /// Single subscription. Ends with the call, with a `Trouble` when it broke.
  Stream<CallEvent> get events;

  /// What the microphone hears: 16 bits, one channel, 16000 samples per second.
  void hear(Uint8List pcm);

  /// Nothing is heard until [hear] is called again.
  void mute();

  /// Takes the word from the agent.
  void hush();

  /// Hangs up. What the agent does goes on.
  Future<void> end();
}

/// Who holds calls: one of the constants, or the account with this [id].
extension type const CallChoice(String id) {
  /// The account of the agent, if it can.
  static const CallChoice automatic = CallChoice('auto');
  static const CallChoice never = CallChoice('off');
}

/// A model that can hold calls, at the account [provider].
typedef CallModel = ({String provider, String id, String name});

final class CallSetup {
  const CallSetup({
    this.chosen = CallChoice.automatic,
    this.providers = const [],
    this.models = const [],
    this.model,
    this.voices = const [],
    this.voice,
  });

  final CallChoice chosen;

  /// Ids of the connected accounts that can hold calls.
  final List<String> providers;

  /// What there is to choose from with [chosen], best first.
  final List<CallModel> models;

  /// The [CallModel.id] of the chosen one, which need not be one of [models].
  /// Null for the best one.
  final String? model;

  /// Names of the voices to choose from.
  final List<String> voices;

  /// Null for the one the company takes.
  final String? voice;

  @override
  bool operator ==(Object other) =>
      other is CallSetup &&
      other.chosen == chosen &&
      other.providers.join(' ') == providers.join(' ') &&
      other.models.join(' ') == models.join(' ') &&
      other.model == model &&
      other.voices.join(' ') == voices.join(' ') &&
      other.voice == voice;

  @override
  int get hashCode => Object.hash(
    chosen,
    providers.join(' '),
    models.join(' '),
    model,
    voices.join(' '),
    voice,
  );
}
