import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/composer/draft_desk.dart';

import 'support.dart';

const _picture = FakeFile(id: 'p', name: 'a.png', mimeType: 'image/png');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeChat chat;

  DraftDesk open({ChatMessage? message}) {
    final desk = DraftDesk(
      chat,
      look: (file) => FcAttachment(id: file.id, name: file.name),
      message: message,
    );
    addTearDown(desk.close);
    return desk;
  }

  setUp(() {
    final machine = FakeMachine();
    chat = machine.addChat(chatId: 'c');
  });

  testWidgets('brings back what was not sent', (tester) async {
    chat.saveDraft(const ChatMessage(text: 'Half a', files: [_picture]));
    final desk = open();
    expect(desk.controller.text.text, 'Half a');
    expect(desk.message.files, [_picture]);
  });

  testWidgets('saves after a pause, and at once when leaving', (tester) async {
    final desk = open();
    desk.controller.text.text = 'Hel';
    await tester.pump(const Duration(milliseconds: 100));
    desk.controller.text.text = 'Hello';
    expect(chat.draft.value.text, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.draft.value.text, 'Hello');
    desk.controller.text.text = 'Hello there';
    desk.flush();
    expect(chat.draft.value.text, 'Hello there');
  });

  testWidgets('a lost picture arrives while the user writes', (tester) async {
    final desk = open();
    desk.controller.text.text = 'Look at';
    chat.saveDraft(const ChatMessage(files: [_picture]));
    await tester.pump(const Duration(milliseconds: 1));
    expect(desk.message.text, 'Look at');
    expect(desk.message.files, [_picture]);
    // One that was taken out does not come back with the next draft.
    desk.controller.draft = const FcDraft(text: 'Look');
    chat.saveDraft(const ChatMessage(files: [_picture]));
    await tester.pump(const Duration(milliseconds: 1));
    expect(desk.message.files, isEmpty);
    desk.flush();
  });

  testWidgets('a late draft does not replace what is being written', (
    tester,
  ) async {
    final desk = open();
    chat.saveDraft(const ChatMessage(text: 'From the disk'));
    await tester.pump();
    expect(desk.controller.text.text, 'From the disk');
    desk.controller.text.text = 'New words';
    chat.saveDraft(const ChatMessage(text: 'From somewhere else'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(desk.controller.text.text, 'New words');
    desk.flush();
  });

  testWidgets('what a talk or a notification adds is in the composer', (
    tester,
  ) async {
    chat.scripts = const [];
    final desk = open();
    void say(String text) {
      desk.onSending();
      chat.send(ChatMessage(text: text));
      desk.onSent();
    }

    say('First');
    await tester.pump();
    chat.saveDraft(const ChatMessage(text: 'Half a thought'));
    await tester.pump();
    expect(desk.message.text, 'Half a thought');
    say('Second');
    await tester.pump();
    expect(desk.message.text, 'Half a thought');
    chat.saveDraft(const ChatMessage(text: 'Half a thought\n\nand a half'));
    await tester.pump();
    expect(desk.message.text, 'Half a thought\n\nand a half');

    // What the machine is asked again is no draft, though it is kept as one.
    desk.controller.clear();
    desk
      ..flush()
      ..onSending();
    chat.saveDraft(const ChatMessage(text: 'First'));
    await tester.pump();
    expect(desk.message.isEmpty, isTrue);
    desk.onSent();
    expect(chat.draft.value.isEmpty, isTrue);
  });

  testWidgets('what is taken back stands above what was written', (
    tester,
  ) async {
    final desk = open();
    desk.controller.text.text = 'New';
    desk.giveBack(const ChatMessage(text: 'Old', files: [_picture]));
    expect(desk.message.text, 'Old\n\nNew');
    expect(desk.message.files, [_picture]);
    desk.flush();
  });

  testWidgets('changing an earlier message keeps the draft', (tester) async {
    final desk = open();
    desk.controller.text.text = 'My draft';
    desk.beginEditing(const UserMessage(id: '1', text: 'Earlier'));
    expect(desk.controller.text.text, 'Earlier');
    desk.controller.text.text = 'Earlier, but better';
    await tester.pump(const Duration(seconds: 1));
    expect(chat.draft.value.text, 'My draft');
    desk.endEditing();
    expect(desk.controller.text.text, 'My draft');
  });

  testWidgets('nothing old is saved after a message was sent', (tester) async {
    final desk = open();
    desk.controller.text.text = 'Send me';
    desk
      ..controller.clear()
      ..onSending();
    chat.send(const ChatMessage(text: 'Send me'));
    desk.onSent();
    await tester.pump(const Duration(seconds: 60));
    expect(chat.draft.value.isEmpty, isTrue);
  });

  testWidgets('keeps what is not part of the message that is sent', (
    tester,
  ) async {
    chat
      ..scripts = const []
      ..saveDraft(const ChatMessage(text: 'Half a', files: [_picture]));
    final desk = open();
    void say(String text) {
      desk.onSending();
      chat.send(ChatMessage(text: text));
      desk.onSent();
    }

    say('Thanks');
    await tester.pump();
    expect(desk.message.text, 'Half a');
    expect(chat.draft.value.text, 'Half a');
    expect(chat.draft.value.files, [_picture]);
    desk.beginEditing(const UserMessage(id: '1', text: 'Earlier'));
    say('Thanks again');
    await tester.pump();
    expect(desk.message.text, 'Earlier');
    expect(chat.draft.value.text, 'Half a');
  });
}
