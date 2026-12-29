import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_phone/fc_phone.dart' show NoticePlan;
import 'package:fc_runtime/testing.dart' show ScriptedModel;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// Answers everything with "ok", but never what mentions the sea.
LlmBackend _model({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) =>
    ScriptedModel()
      ..otherwise = (request) => request.messages.last.text.contains('sea')
          ? StreamController<LlmEvent>().stream
          : FakeLlm.say('ok')(request);

const Map<String, Object?> _config = {
  'model': {'default': 'fake/fake-model'},
};

/// *Delete everything* in the whole app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Machine> machineOf(AppPhone phone) async {
    final machine = phone.core.fleet.find(phoneMachineId)!;
    await until(machine.agents.all, (agents) => agents.isNotEmpty);
    return machine;
  }

  Future<ChatHandle> say(AppPhone phone, String text) async {
    final machine = await machineOf(phone);
    final chat = machine.newChat(machine.agents.all.value.first.id);
    chat.send(ChatMessage(text: text));
    return chat;
  }

  Future<void> answer(ChatHandle chat) async {
    final timeline = await until(
      chat.timeline,
      (timeline) => timeline.items.whereType<AgentReply>().isNotEmpty,
    );
    expect(timeline.items.whereType<AgentReply>(), isNotEmpty);
  }

  /// What a user leaves in many places.
  Future<void> live(AppPhone phone) async {
    final core = phone.core;
    core.preferences
      ..isWelcomed.value = true
      ..text('search_recent').value = 'plans';
    final chat = await say(phone, 'Hello');
    await answer(chat);
    chat
      ..saveDraft(const ChatMessage(text: 'half a thought'))
      ..close();
    File('${phone.paths.borrowed}/report.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('of an agent on another machine');
    await phone.phone.plannedNotices.add(
      NoticePlan(
        askedBy: 'Agent',
        title: 'Call Ana',
        body: '',
        at: DateTime.utc(2100),
      ),
    );
    final picture = await core.parts.files.reserve('picture.jpg');
    File(picture).writeAsStringSync('a picture');
    await core.preferences.flush();
  }

  void expectNothingOf(AppPhone phone, String agent) {
    expect(phone.phone.webViews!.forgotten, contains(agent));
    expect(phone.phone.plannedNotices.kept, isEmpty);
    expect(phone.native.sandbox.forgotten, contains('agent:$agent'));
    expect(File('${phone.paths.borrowed}/report.txt').existsSync(), isFalse);
    expect(Directory('${phone.paths.temporary}/phone').listSync(), isEmpty);
    expect(phone.core.preferences.isWelcomed.value, isFalse);
    expect(phone.core.preferences.text('search_recent').value, isNull);
    expect(File(phone.paths.phone.erasing).existsSync(), isFalse);
  }

  Future<List<ChatSummary>> chats(AppPhone phone) async {
    final feed = phone.core.fleet.chats(const ChatFilter());
    addTearDown(feed.close);
    return (await until(feed.state, (state) => !state.isLoading)).chats;
  }

  test('the app can be used again at once', () async {
    final phone = AppPhone(llm: _model)..config = _config;
    await phone.open();
    await live(phone);
    final agent = phone.core.phone.agents.all.value.first.id;
    expect(await chats(phone), hasLength(1));

    await phone.core.phone.storage.eraseEverything();
    expect(phone.core.phone.state.value, isA<PhoneReady>());
    expectNothingOf(phone, agent);
    expect(await chats(phone), isEmpty);

    // It is a new phone: somebody signs in and chooses the model again.
    final accounts = phone.core.phone.accounts;
    await accounts.connect('fake', key: 'sk-another');
    await accounts.setDefault(const ModelRef('fake', 'fake-model'));
    final chat = await say(phone, 'Is anybody there?');
    await answer(chat);
    chat.close();
  });

  test('while an agent works, and with messages that wait', () async {
    final phone = AppPhone(llm: _model)..config = _config;
    await phone.open();
    final chat = await say(phone, 'Tell me about the sea');
    await until(phone.core.host.isBusy, (isBusy) => isBusy);
    chat.send(const ChatMessage(text: 'And about ships'));
    await phone.core.phone.storage.eraseEverything().timeout(
      const Duration(seconds: 20),
    );
    chat.close();
    await machineOf(phone);
    expect(await chats(phone), isEmpty);
    expect(phone.core.host.isBusy.value, isFalse);
  });

  test('is finished by the next process, which begins with Welcome', () async {
    final phone = AppPhone(llm: _model)..config = _config;
    await phone.open();
    await live(phone);
    final agent = phone.core.phone.agents.all.value.first.id;
    // The process ends right after the decision.
    await phone.endProcess();
    File(phone.paths.phone.erasing).createSync();

    await phone.open();
    expect(phone.app!.navigator.place.covers, [isA<WelcomeCover>()]);
    expectNothingOf(phone, agent);
    expect(await chats(phone), isEmpty);
  });
}
