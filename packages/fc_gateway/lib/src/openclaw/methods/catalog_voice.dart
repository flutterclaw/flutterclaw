import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import 'catalog_voicewake.dart';
import 'method_table.dart';

const Map<String, Object?> _ttsOff = {
  'enabled': false,
  'auto': 'off',
  'provider': '',
  'persona': null,
  'personas': <Object?>[],
  'fallbackProvider': null,
  'fallbackProviders': <Object?>[],
  // A file of the reference; there is none, and no path of the phone.
  'prefsPath': '',
  'providerStates': <Object?>[],
};

const Map<String, Object?> _nothing = {
  'ready': false,
  'providers': <Object?>[],
};

/// What asks for the phone to produce or take in speech. Clients do both on
/// their own device when this is not there.
const Map<String, String> _noSpeech = {
  'tts.enable': Scope.write,
  'tts.disable': Scope.write,
  'tts.setProvider': Scope.write,
  'tts.speak': Scope.write,
  'tts.convert': Scope.write,
  'talk.speak': Scope.talk,
  'talk.mode': Scope.talk,
};

Object? _setWake(MethodCall call) {
  final words = call.params.raw('triggers');
  if (words is! List<Object?>) {
    throw const OpenClawError.invalid(
      'voicewake.set requires triggers: string[]',
    );
  }
  final triggers = VoiceWake(call.runtime.storage).save(words);
  announceWakeWords(call.hub, triggers);
  return {'triggers': triggers};
}

/// Tells operators and nodes the new wake words.
void announceWakeWords(OpenClawHub hub, List<String> triggers) {
  final payload = {'triggers': triggers};
  hub.broadcast('voicewake.changed', payload);
  hub.nodes.tellNodes('voicewake.changed', payload);
}

/// Adds `voicewake.*`, `tts.*` and `talk.*`.
void registerVoice(MethodTable table) {
  table
    ..add(
      'voicewake.get',
      (call) => {'triggers': VoiceWake(call.runtime.storage).triggers},
      scope: Scope.read,
      alsoForNodes: true,
    )
    ..add('voicewake.set', _setWake, scope: Scope.write, alsoForNodes: true)
    ..add(
      'voicewake.routing.get',
      (call) => {'config': VoiceWake(call.runtime.storage).routing},
      scope: Scope.read,
      alsoForNodes: true,
    )
    ..add('tts.status', (call) => _ttsOff, scope: Scope.read)
    ..add(
      'tts.providers',
      (call) => {'providers': <Object?>[], 'active': ''},
      scope: Scope.read,
    )
    // Asked by the apps without looking at what is advertised.
    ..add(
      'talk.config',
      (call) => {'config': <String, Object?>{}},
      scope: Scope.read,
      isAdvertised: false,
    )
    ..add(
      'talk.catalog',
      (call) => {
        'modes': <Object?>[],
        'transports': <Object?>[],
        'brains': <Object?>[],
        'speech': _nothing,
        'transcription': _nothing,
        'realtime': _nothing,
      },
      scope: Scope.read,
      isAdvertised: false,
    )
    ..announceEvents(const ['voicewake.changed']);
  for (final MapEntry(key: name, value: scope) in _noSpeech.entries) {
    table.add(
      name,
      (call) => throw const OpenClawError.unavailable(
        'speech is not available on this gateway',
      ),
      scope: scope,
      isAdvertised: false,
    );
  }
}
