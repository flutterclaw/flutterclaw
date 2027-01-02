/// Questions, files, commands and settings of a chat with the agent of the
/// phone.
library;

import 'dart:convert';
import 'dart:io';

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/files.dart';
import 'package:fc_client/src/api/models.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/ports/outbox.dart' show unbornPrefix;
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

/// One white pixel.
final List<int> _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/'
  'PchI7wAAAABJRU5ErkJggg==',
);

LocalFile _file(String name, String mimeType, List<int> content) {
  final directory = Directory.systemTemp.createTempSync('fc_files');
  addTearDown(() => directory.deleteSync(recursive: true));
  final file = File('${directory.path}/$name')..writeAsBytesSync(content);
  return LocalFile(
    id: name,
    name: name,
    mimeType: mimeType,
    path: file.path,
    size: content.length,
    read: (_) => file.openRead(),
  );
}

Future<List<int>> _bytesOf(ChatFile file) async => [
  await for (final piece in file.open()) ...piece,
];

/// What the machine tells when a goal begins.
const String _goesOn =
    'notice: message The agent goes on by itself while steps are open, for up '
    'to 20 turns. Stop it with /goal pause.';

void main() {
  late PhoneRig rig;
  late ChatHandle chat;
  late Viewer viewer;
  setUp(() async {
    rig = await PhoneRig.open();
    chat = rig.newChat();
    viewer = Viewer(chat);
  });

  String say(String text) => chat.send(ChatMessage(text: text));

  test('a question is answered where it came up', () async {
    rig.model
      ..calls('clarify', {
        'questions': [
          {
            'question': 'Which color?',
            'choices': ['Red', 'Blue'],
          },
        ],
      })
      ..says('Blue it is.');
    say('Paint it');
    await until(() => viewer.items.whereType<AskItem>().isNotEmpty);
    final ask = viewer.items.whereType<AskItem>().single.ask as QuestionAsk;
    expect(ask.questions.single.text, 'Which color?');
    final outcome = await chat.answer(ask, {
      ask.questions.single.id: ['Blue'],
    });
    expect(outcome, AskOutcome.accepted);
    await viewer.sees([
      'me: Paint it',
      'work: clarify done',
      'ask: AskAnswered',
      'agent: Blue it is.',
    ]);
    final state = viewer.items.whereType<AskItem>().single.state as AskAnswered;
    expect(state.answers?.values.single, ['Blue']);
  });

  test('files go along and can be read again', () async {
    rig.model.says('A pixel and a note.');
    final id = chat.send(
      ChatMessage(
        text: 'What is this?',
        files: [
          _file('dot.png', 'image/png', _picture),
          _file('note.txt', 'text/plain', utf8.encode('Buy milk')),
        ],
      ),
    );
    expect(
      (viewer.items.single as UserMessage).files.map((file) => file.name),
      ['dot.png', 'note.txt'],
    );
    await viewer.sees(['me: What is this?', 'agent: A pixel and a note.']);
    expect(viewer.items.first.id, id);

    final ref = chat.details.value.ref!;
    chat.close();
    await rig.restartApp();
    final again = Viewer(rig.openChat(ref));
    await again.sees(['me: What is this?', 'agent: A pixel and a note.']);
    await until(() => again.chat.timeline.value.state == TimelineState.current);
    final message = again.items.first as UserMessage;
    expect(message.id, id);
    expect(message.files, hasLength(2));
    expect(message.files.first.isImage, isTrue);
    expect(await _bytesOf(message.files.first), _picture);
    expect(utf8.decode(await _bytesOf(message.files.last)), 'Buy milk');

    // Saying it again takes the files along.
    rig.model.says('Still a pixel and a note.');
    await again.chat.regenerate();
    await again.sees(['me: What is this?', 'agent: Still a pixel and a note.']);
    expect((again.items.first as UserMessage).files, hasLength(2));
  });

  test('the words of a voice note appear before the answer', () async {
    rig.model.says('Hi.');
    say('Hello');
    await viewer.sees(['me: Hello', 'agent: Hi.']);
    final note = await rig.phone.voiceNote();
    final gate = rig.model.waits();
    await rig.phone.submit(
      '',
      sessionId: chat.details.value.ref!.chatId,
      attachments: [note],
    );
    await until(() => viewer.said.contains('me: Spoken words.'));
    expect(viewer.said.where((line) => line.startsWith('me: ')), hasLength(2));
    await gate.reached;
    gate.open();
  });

  test('a draft survives the end of the app', () async {
    rig.model.says('Hi.');
    chat.saveDraft(const ChatMessage(text: 'Hel'));
    expect(chat.draft.value.text, 'Hel');
    say('Hello');
    expect(chat.draft.value.isEmpty, isTrue);
    chat.saveDraft(const ChatMessage(text: 'And'));
    await viewer.sees(['me: Hello', 'agent: Hi.']);
    final ref = chat.details.value.ref!;
    chat.close();
    await rig.restartApp();
    expect(rig.openChat(ref).draft.value.text, 'And');
  });

  group('commands', () {
    test('what the machine says is shown', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      final commands = await chat.commands();
      expect(commands.map((command) => command.name), contains('status'));
      expect(await chat.run('/status'), isA<CommandDone>());
      await until(() => viewer.items.last is ChatNotice);
      final notice = viewer.items.last as ChatNotice;
      expect(notice.kind, NoticeKind.commandOutput);
      expect(notice.text, contains('fake-model'));
    });

    test('a command that is for the agent shows as it was typed', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      rig.model.says('I learn it.');
      await chat.run('/goal Learn Dart');
      const all = [
        'me: Hello',
        'agent: ok',
        'me: /goal Learn Dart',
        'agent: I learn it.',
      ];
      await viewer.sees([...all.take(2), _goesOn, ...all.skip(2)]);
      expect(
        rig.model.requests.last.messages.last.text,
        contains('Goal: Learn Dart'),
      );
      await until(() => !chat.details.value.isRunning);
      final ref = chat.details.value.ref!;
      chat.close();
      await rig.restartApp();
      final again = Viewer(rig.openChat(ref));
      await until(
        () => again.chat.timeline.value.state == TimelineState.current,
      );
      expect(again.said, all);
    });

    test('a chat can begin with a command for the agent', () async {
      rig.model.says('I learn it.');
      await chat.run('/goal Learn Dart');
      expect(viewer.said, ['me: /goal Learn Dart (sending)']);
      await viewer.sees([
        'me: /goal Learn Dart',
        'agent: I learn it.',
        _goesOn,
      ]);
      expect(
        rig.model.requests.last.messages.last.text,
        contains('Goal: Learn Dart'),
      );
    });

    test('the agent goes on with a goal until its steps are done', () async {
      Map<String, Object?> steps(String second) => {
        'todos': [
          {'id': '1', 'content': 'Recipe 1', 'status': 'completed'},
          {'id': '2', 'content': 'Recipe 2', 'status': second},
        ],
      };
      rig.model
        ..calls('todo_list', steps('pending'))
        ..says('I have written 1 of the 2 recipes. 1 is left.')
        ..calls('todo_list', steps('completed'))
        ..says('Both are written.');
      await chat.run('/goal Write two recipes into files');
      const end =
          'agent: No step of the goal is open any more, so the agent stops here.';
      await until(() => viewer.said.contains(end));
      bool isSpoken(String line) =>
          line.startsWith('me: ') || line.startsWith('agent: ');
      const spoken = [
        'me: /goal Write two recipes into files',
        'agent: I have written 1 of the 2 recipes. 1 is left.',
        'agent: Both are written.',
        end,
      ];
      expect(viewer.said.where(isSpoken), spoken);
      expect(viewer.said.last, _goesOn);
      final ref = chat.details.value.ref!;
      chat.close();
      await rig.restartApp();
      final again = Viewer(rig.openChat(ref));
      await until(
        () => again.chat.timeline.value.state == TimelineState.current,
      );
      expect(again.said.where(isSpoken), spoken);
    });

    test('a chat can begin with a command for the machine', () async {
      await chat.run('/version');
      await until(() => viewer.items.lastOrNull is ChatNotice);
      expect(viewer.items, hasLength(1));
      expect(rig.model.requests, isEmpty);
    });

    test('a chat can begin with something that looks like one', () async {
      rig.model.says('That is a folder.');
      await chat.run('/etc/hosts');
      await viewer.sees(['me: /etc/hosts', 'agent: That is a folder.']);
    });

    test('some are about the chat itself', () async {
      rig.model
        ..says('Red.')
        ..says('Blue.');
      say('A color');
      await viewer.sees(['me: A color', 'agent: Red.']);
      await chat.run('/retry');
      await viewer.sees(['me: A color', 'agent: Blue.']);
      final reply = await chat.run('/undo');
      expect((reply as CommandFillsComposer).text, 'A color');
      await viewer.sees([]);
      final next = await chat.run('/new');
      expect((next as CommandOpensChat).chat.chatId, startsWith(unbornPrefix));
    });
  });

  group('settings', () {
    ModelOption model(String id, {String provider = 'fake'}) =>
        ModelOption(id: id, name: id, provider: provider);

    test('are chosen before the first message', () async {
      await chat.setModel(model('fake-model'));
      await chat.setEffort('high');
      expect(chat.details.value.modelId, 'fake-model');
      expect(chat.details.value.modelProvider, 'fake');
      expect(chat.details.value.effort, 'high');
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      await until(() => !chat.details.value.isRunning);
      expect(chat.details.value.effort, 'high');
      expect(rig.model.requests.single.effort?.name, 'high');
    });

    test('the levels of a model are those it has', () async {
      await rig.machine.models.refresh(force: true);
      expect(rig.machine.models.menu.value.options.first.efforts, [
        'low',
        'medium',
        'high',
      ]);
    });

    test('are changed later', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      expect(chat.details.value.effort, isNull);
      await chat.setEffort('low');
      await until(() => chat.details.value.effort == 'low');
      await expectLater(
        chat.setModel(model('fake-model', provider: 'nobody')),
        throwsA(isA<Trouble>()),
      );
      await chat.setModel(model('other-model'));
      await until(() => chat.details.value.modelId == 'other-model');
      expect(chat.details.value.modelProvider, 'fake');
      say('Hello again');
      await viewer.sees([
        'me: Hello',
        'agent: ok',
        'me: Hello again',
        'agent: ok',
      ]);
      final reply = viewer.items.last as AgentReply;
      expect(reply.model, anyOf(isNull, contains('other-model')));
    });

    test('a short chat is not summarized, and that is said', () async {
      say('Hello');
      await viewer.sees(['me: Hello', 'agent: ok']);
      await until(() => !chat.details.value.isRunning);
      await chat.compact();
      await until(() => viewer.items.last is ChatNotice);
    });

    test('a long chat stays as it is when it was summarized', () async {
      for (final word in ['one', 'two', 'three', 'four']) {
        rig.model.says('$word ' * 10000);
        say(word);
        await until(
          () => viewer.items.length.isEven && !chat.details.value.isRunning,
        );
      }
      final before = [...viewer.items];
      await chat.compact();
      say('And now?');
      await until(
        () =>
            viewer.items.length == before.length + 2 &&
            !chat.details.value.isRunning,
      );
      for (final (index, item) in before.indexed) {
        expect(viewer.items[index].id, item.id);
      }
      final read = rig.model.requests.last.messages;
      expect(read.map((message) => message.text), isNot(contains('one')));
    });
  });

  test('the title and the numbers of a chat', () async {
    say('Hello');
    await viewer.sees(['me: Hello', 'agent: ok']);
    await until(() => chat.details.value.title == 'Scripted chat');
    final details = chat.details.value;
    expect(details.agent.id, 'default');
    expect(details.contextLimit, 128000);
    expect(details.contextUsed, greaterThan(0));
    expect(details.isReadOnly, isFalse);
    expect(details.ref, isA<ChatRef>());
  });
}
