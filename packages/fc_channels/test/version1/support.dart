import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../../../fc_runtime/test/migration/support.dart';
import '../telegram/fake_telegram.dart' show until;

export '../../../fc_runtime/test/migration/support.dart'
    show transcriptOf, sessionsOf, updateTime;
export '../telegram/fake_telegram.dart' show until;

/// A phone with one messenger of version 1, which is updated with the real
/// migration and connected to a server on this computer.
final class Version1Phone {
  final UpdatedPhone _phone = UpdatedPhone();
  late LocalRuntime runtime;
  late LocalChannelHub hub;
  final List<JsonMap> _list = [];

  /// A secret in the keychain of version 1. Returns what its settings had.
  String secret(String name, String value) => _phone.legacy.secret(name, value);

  Map<String, String> get keychain => _phone.host.secrets.values;

  /// Everything in the files of this version.
  String get files => _phone.newFiles;

  /// The settings of version 1 for the only messenger.
  void hadMessenger(String id, JsonMap settings) => _phone.legacy.config({
    'channels': {
      id: {'enabled': true, ...settings},
    },
  });

  /// A conversation of version 1, which was on its list. Each is a minute newer
  /// than the one before.
  void hadChat(String key) {
    final at = DateTime.utc(2027, 1, 1, 10, _list.length);
    final chat = _phone.legacy.transcript(key, at: at)
      ..user('The dog is called Rex')
      ..assistant('Noted');
    _list.add(chat.entry(key, lastActivity: at));
    _phone.legacy.index(_list);
  }

  /// A routine whose results version 1 sent into the chats.
  void hadRoutine() => _phone.legacy.writeJson('workspace/cron/jobs.json', [
    {
      'id': 'daily',
      'name': 'Daily',
      'task': 'Say good morning',
      'cron_expression': '0 9 * * *',
      'repeat': true,
      'enabled': true,
    },
  ]);

  /// Updates, and connects [kind] to its server.
  Future<void> update(ChannelKind kind) async {
    runtime = await _phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    final http = ServiceClient();
    addTearDown(http.close);
    hub = LocalChannelHub(
      runtime,
      kinds: [kind],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
    );
    addTearDown(hub.close);
    runtime.attachChannels(hub);
    await hub.start();
  }

  ChannelView get view => hub.channels.single;

  JsonMap get settings => hub.settingsOf(view.id);

  SessionRecord? at(String place) =>
      runtime.sessions.findByKey('agent:default:$place');

  /// Waits for the answer to [text] in the conversation at [place], and returns
  /// everything in it.
  Future<List<String>> answered(String place, String text) async {
    List<String> read() => switch (at(place)) {
      null => const [],
      final session => transcriptOf(runtime, session.id),
    };
    bool isThere(List<String> lines) {
      final asked = lines.indexWhere((line) => line.endsWith(text));
      return asked >= 0 && asked + 1 < lines.length;
    }

    await until(() => isThere(read()));
    return read();
  }

  /// Where the results of [hadRoutine] go.
  String? get resultsGoTo => runtime.cron.find('daily')!.deliver?.chatId;

  /// Runs that routine, which has [text] to say.
  Future<void> run(String text) async {
    _phone.model.says(text);
    await runtime.cron.trigger('daily', requestId: text, by: Principal.owner);
  }
}

/// That of [Version1Phone.hadChat] with [text], which was answered there.
Matcher goesOnWith(String text) => equals([
  'user: The dog is called Rex',
  'assistant: Noted',
  endsWith(text),
  'assistant: ok',
]);
