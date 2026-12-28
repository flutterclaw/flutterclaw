/// `/btw` and `/background` with the agent of the phone.
library;

import 'dart:convert';

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/testing/fake_file.dart';
import 'package:fc_runtime/fc_runtime.dart' show SessionQuery, ToolRisk;
import 'package:fc_runtime/testing.dart' show FakeTool;
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  late ChatHandle chat;
  late Viewer viewer;

  setUp(() async {
    rig = await PhoneRig.open();
    chat = rig.newChat();
    viewer = Viewer(chat);
  });

  Future<void> begin() async {
    rig.model.says('Take the train.');
    chat.send(const ChatMessage(text: 'How do I get to Rome?'));
    await viewer.sees(['me: How do I get to Rome?', 'agent: Take the train.']);
    await until(() => !chat.details.value.isRunning);
  }

  List<String> chats() => [
    for (final session
        in rig.phone.runtime.sessions
            .list(const SessionQuery(includeHidden: true))
            .sessions)
      session.id,
  ];

  test('both are offered, and take words', () async {
    await begin();
    final commands = {
      for (final command in await chat.commands())
        for (final name in [command.name, ...command.aliases]) name: command,
    };
    for (final name in ['btw', 'bg', 'background']) {
      expect(commands[name]?.worksHere, isTrue, reason: name);
      expect(commands[name]?.argumentHint, isNotNull, reason: name);
    }
  });

  test('a question is answered while the agent works', () async {
    await begin();
    final turn = rig.model.waits(first: 'Hotel', then: ' Roma.');
    chat.send(const ChatMessage(text: 'Where do I sleep?'));
    await turn.reached;
    final aside = rig.model.waits(then: 'By train.');
    await chat.run('/btw What did you say?');
    await aside.reached;
    const before = [
      'me: How do I get to Rome?',
      'agent: Take the train.',
      'me: Where do I sleep?',
    ];
    await viewer.sees([
      ...before,
      'agent: Hotel…',
      'question: What did you say? > waiting',
    ]);
    aside.open();
    await viewer.sees([
      ...before,
      'agent: Hotel…',
      'question: What did you say? > By train.',
    ]);
    turn.open();
    await viewer.sees([
      ...before,
      'agent: Hotel Roma.',
      'question: What did you say? > By train.',
    ]);
    await until(() => !chat.details.value.isRunning);
    final id = chat.details.value.ref!.chatId;
    expect(rig.phone.transcript(id), hasLength(4));
    await until(() => chats().length == 1);

    // Neither is a part of the chat, so the next start of the app has none.
    await rig.restartApp();
    final again = Viewer(rig.openChat(rig.lastRef));
    await again.sees([...before, 'agent: Hotel Roma.']);
    expect(rig.model.requests, hasLength(3), reason: 'nothing is asked again');
  });

  test('a task goes on in a chat of its own', () async {
    await begin();
    final task = rig.model.waits(then: 'Three are free.');
    await chat.run('/background Look for hotels');
    await task.reached;
    await rig.drop();
    task.open();
    await viewer.sees([
      'me: How do I get to Rome?',
      'agent: Take the train.',
      'task: Look for hotels > Three are free.',
    ]);
    final own = (viewer.items.last as SideItem).chat!;
    expect(chats(), contains(own.chatId));
    await Viewer(rig.openChat(own))
        .sees(['me: Look for hotels', 'agent: Three are free.']);
  });

  test('a question with files goes beside the chat as well', () async {
    await begin();
    final turn = rig.model.waits(then: 'Hotel Roma.');
    chat.send(const ChatMessage(text: 'Where do I sleep?'));
    await turn.reached;
    rig.model.says('Milk.');
    chat.send(
      ChatMessage(
        text: '/btw What do I need?',
        files: [
          FakeFile(
            id: 'note',
            name: 'note.txt',
            mimeType: 'text/plain',
            bytes: utf8.encode('Buy milk'),
          ),
        ],
      ),
    );
    const before = [
      'me: How do I get to Rome?',
      'agent: Take the train.',
      'me: Where do I sleep?',
    ];
    await viewer.sees([...before, 'question: What do I need? > Milk.']);
    expect(rig.model.requests.last.messages.last.text, contains('Buy milk'));
    turn.open();
    await viewer.sees([
      ...before,
      'agent: Hotel Roma.',
      'question: What do I need? > Milk.',
    ]);
    final id = chat.details.value.ref!.chatId;
    expect(rig.phone.transcript(id), hasLength(4));
  });

  test('a task asks for permission in its own chat', () async {
    await begin();
    rig.phone.runtime.tools.register(
      FakeTool('send_mail', risk: ToolRisk.outbound, scope: 'mail to Ben'),
    );
    rig.model
      ..calls('send_mail')
      ..says('Sent.');
    await chat.run('/bg Mail Ben');
    await until(() => rig.machine.asks.value.isNotEmpty);
    final side = viewer.items.last as SideItem;
    expect(side.state, isA<SideWaiting>());
    // The card leads there while the task waits.
    final ask = rig.machine.asks.value.single as ApprovalAsk;
    expect(side.chat, ask.chat);
    expect(viewer.items.whereType<AskItem>(), isEmpty);
    final own = Viewer(rig.openChat(side.chat!));
    await until(() => own.items.whereType<AskItem>().isNotEmpty);
    await own.chat.decide(ask, ApprovalChoice.once);
    await viewer.sees([
      'me: How do I get to Rome?',
      'agent: Take the train.',
      'task: Mail Ben > Sent.',
    ]);
  });

  test('stopping the agent leaves a question alone', () async {
    await begin();
    final turn = rig.model.waits(first: 'Hotel');
    chat.send(const ChatMessage(text: 'Where do I sleep?'));
    await turn.reached;
    final aside = rig.model.waits(then: 'By train.');
    await chat.run('/btw What did you say?');
    await aside.reached;
    await chat.stop();
    await until(() => !chat.details.value.isRunning);
    expect(viewer.said.last, 'question: What did you say? > waiting');
    aside.open();
    await until(
      () => viewer.said.last == 'question: What did you say? > By train.',
    );
  });

  test('a chat can begin with a task', () async {
    rig.model.says('Three are free.');
    await chat.run('/bg Look for hotels');
    await viewer.sees(['task: Look for hotels > Three are free.']);
    expect(rig.phone.transcript(chat.details.value.ref!.chatId), isEmpty);
  });

  test('when the agent of the phone dies the waiting ends', () async {
    await begin();
    final aside = rig.model.waits();
    await chat.run('/btw What did you say?');
    await aside.reached;
    await rig.crashServer();
    await viewer.sees([
      'me: How do I get to Rome?',
      'agent: Take the train.',
      'question: What did you say? > lost',
    ]);
  });
}
