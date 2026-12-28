import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart';

import '../../fc_hermes/live/support/bash_shell.dart';
import '../../fc_hermes/live/support/lab.dart';
import '../../fc_hermes/live/support/tcp_cut.dart';
import 'support/lent_phone.dart';
import 'support/user.dart';

/// What the screens of the app do with a machine, against a real gateway.
///
/// Run with `dart run live/machine.dart [scenario ...]`. The environment names
/// the gateway, see `packages/fc_hermes/live`.
Future<void> main(List<String> arguments) => runScenarios(arguments, {
  'wrong-key': _wrongKey,
  'chat': _chat,
  'footer': _footer,
  'approvals': _approvals,
  'question': _question,
  'busy': _busy,
  'aside': _aside,
  'edit-branch': _editAndBranch,
  'files': _files,
  'lists': _lists,
  'books': _books,
  'cut': _cut,
  'lent-data': _lentData,
  'lent-shell': _lentShell,
});

Future<void> _wrongKey() async {
  final user = User();
  try {
    final end = await user.signIn(key: 'not-the-key');
    final kind = end is SignInFailed ? end.trouble.kind : null;
    expect(kind == TroubleKind.signInNeeded, 'Ended with ${kind?.name}');
    expect(user.fleet.machines.value.isEmpty, 'The machine was added');
  } finally {
    await user.close();
  }
}

Future<void> _chat() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: 'Look around [[tool]] [[reason]]'));
  await user.answered(chat);
  final items = chat.timeline.value.items;
  expect(items.first is UserMessage, 'Items: $items');
  final work = items.whereType<Work>().single;
  final step = work.entries.whereType<ToolStep>().first;
  expect(step.state == StepState.done, 'The step is ${step.state}');
  final ref = chat.details.value.ref!;
  chat.close();
  // The same chat from the list, as after a restart of the app.
  final again = machine.openChat(ref.agentId, ref.chatId);
  await user.until(
    'the chat is read again',
    again.timeline,
    (timeline) => timeline.items.whereType<AgentReply>().isNotEmpty,
  );
  expect(again.timeline.value.items.first is UserMessage, 'No first message');
  again.close();
});

/// The gateway of the scenarios ends each answer with a line about the model.
Future<void> _footer() => User.withMachine((user, machine) async {
  AgentReply last(ChatHandle chat) =>
      chat.timeline.value.items.whereType<AgentReply>().last;
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: 'say hi'));
  await user.answered(chat);
  final watched = last(chat);
  final footer = watched.footer;
  expect(footer != null && footer.contains('mock-1'), 'The footer: $footer');
  expect(!watched.text.contains(footer!), 'It is in the text: $watched');
  final ref = chat.details.value.ref!;
  chat.close();
  // As on another phone, which has only the stored rows.
  await User.withMachine((other, machine) async {
    final again = machine.openChat(ref.agentId, ref.chatId);
    await other.answered(again);
    final loaded = last(again);
    expect(loaded.text == watched.text, 'Loaded: ${loaded.text}');
    expect(loaded.footer == footer, 'Loaded: ${loaded.footer}');
    again.close();
  });
});

Future<void> _approvals() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  for (final (choice, state) in [
    (ApprovalChoice.deny, StepState.skipped),
    (ApprovalChoice.once, StepState.done),
    (ApprovalChoice.chat, StepState.done),
  ]) {
    chat.send(const ChatMessage(text: '[[danger]]'));
    final asks = await user.until(
      'the request is there',
      user.fleet.asks,
      (asks) => asks.isNotEmpty,
    );
    final ask = asks.single as ApprovalAsk;
    expect(ask.action.isNotEmpty, 'The card does not say what happens');
    expect(ask.choices.contains(choice), 'Choices: ${ask.choices}');
    expect(
      await machine.decide(ask, choice) == AskOutcome.accepted,
      'The answer was not accepted',
    );
    await user.answered(chat);
    final step = user.lastStep(chat);
    expect(step.state == state, '${choice.name}: the step is ${step.state}');
    expect(user.fleet.asks.value.isEmpty, 'The request is still there');
  }
  // Allowed for this chat, so nobody is asked.
  chat.send(const ChatMessage(text: '[[danger]]'));
  await user.answered(chat);
  expect(user.lastStep(chat).state == StepState.done, 'Asked again');
  chat.close();
});

Future<void> _question() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: '[[clarify]]'));
  final asks = await user.until(
    'the question is there',
    user.fleet.asks,
    (asks) => asks.isNotEmpty,
  );
  final ask = asks.single as QuestionAsk;
  final question = ask.questions.single;
  expect(question.choices.length > 1, 'No choices');
  final answer = question.choices.last.value;
  await chat.answer(ask, {
    question.id: [answer],
  });
  await user.answered(chat);
  expect(
    chat.timeline.value.items.whereType<AskItem>().single.state is AskAnswered,
    'The question is still open',
  );
  chat.close();
});

/// Speaks to an agent that works, lets a message wait, and stops it.
Future<void> _busy() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: '[[slowtool]]'));
  await user.until('it works', chat.timeline, (_) => user.isUsingTool(chat));
  chat
    ..send(const ChatMessage(text: 'look left too'))
    ..send(const ChatMessage(text: 'and later'), mode: SendMode.afterThis);
  await user.until(
    'the later message is answered',
    chat.timeline,
    (timeline) =>
        timeline.items.whereType<AgentReply>().length >= 2 &&
        !chat.details.value.isRunning,
  );
  final said = [
    for (final item in chat.timeline.value.items)
      if (item is UserMessage) item.text,
  ];
  expect(
    said.join('|') == '[[slowtool]]|look left too|and later',
    'Said: $said',
  );
  chat.send(const ChatMessage(text: '[[slow]]'));
  await user.until(
    'words arrive',
    chat.timeline,
    (timeline) => timeline.items.whereType<AgentReply>().any((r) => r.isLive),
  );
  await chat.stop();
  await user.until(
    'it has stopped',
    chat.details,
    (details) => !details.isRunning,
  );
  chat.close();
});

/// Asks beside an agent that works, and gives it a task for the background.
Future<void> _aside() => User.withMachine((user, machine) async {
  final offered = {
    for (final it in await machine.newChat('default').commands())
      if (it.worksHere) it.name,
  };
  expect(offered.contains('btw'), '/btw is not offered: $offered');
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: 'hello'));
  await user.answered(chat);
  chat.send(const ChatMessage(text: '[[slowtool]]'));
  await user.until('it works', chat.timeline, (_) => user.isUsingTool(chat));
  List<SideItem> sides() => [
    ...chat.timeline.value.items.whereType<SideItem>(),
  ];
  expect(await chat.run('/btw what did I say') is CommandDone, 'Not asked');
  expect(sides().single.state is SideWaiting, 'It does not wait');
  await user.until('the answer', chat.timeline, (_) {
    return sides().single.state is! SideWaiting;
  });
  final answer = sides().single.state;
  expect(
    answer is SideAnswered && answer.text.isNotEmpty,
    'The answer is $answer',
  );
  expect(chat.details.value.isRunning, 'The turn has ended');
  chat.send(
    ChatMessage(text: '/btw what does it say', files: [_hello(user.directory)]),
  );
  await user.until('the answer about the file', chat.timeline, (_) {
    return sides().length == 2 && sides().last.state is! SideWaiting;
  });
  final about = sides().last.state;
  expect(about is SideAnswered, 'The answer about the file is $about');
  await chat.run('/background count the files');
  await user.until('the result', chat.timeline, (_) {
    return sides().last.state is! SideWaiting;
  });
  final SideItem(:state, chat: own) = sides().last;
  expect(state is SideAnswered, 'The result is $state');
  await user.answered(chat);
  final said = [
    for (final item in chat.timeline.value.items)
      if (item is UserMessage) item.text,
  ];
  expect(said.join('|') == 'hello|[[slowtool]]', 'Said: $said');
  expect(sides().length == 3, 'Not on the screen: ${sides().length}');
  chat.close();
  final task = machine.openChat(own!.agentId, own.chatId);
  await user.until(
    'the chat of the task',
    task.timeline,
    (timeline) => timeline.items.whereType<AgentReply>().isNotEmpty,
  );
  task.close();
  final fresh = machine.newChat('default');
  await fresh.run('/btw who are you');
  await user.until('a chat that begins with it', fresh.timeline, (timeline) {
    final items = timeline.items;
    return items.length == 1 &&
        items.single is SideItem &&
        (items.single as SideItem).state is SideAnswered;
  });
  fresh.close();
});

Future<void> _editAndBranch() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  for (final text in ['first', 'second']) {
    chat.send(ChatMessage(text: text));
    await user.answered(chat);
  }
  final first = chat.timeline.value.items.whereType<AgentReply>().first;
  final branch = await chat.branch(first.id);
  final other = machine.openChat(branch.agentId, branch.chatId);
  await user.until(
    'the branch has the first answer',
    other.timeline,
    (timeline) => timeline.items.length == 2,
  );
  other.close();
  final second = chat.timeline.value.items.whereType<UserMessage>().last;
  await chat.edit(second.id, const ChatMessage(text: 'changed'));
  await user.answered(chat);
  final said = [
    for (final item in chat.timeline.value.items)
      if (item is UserMessage) item.text,
  ];
  expect(said.join('|') == 'first|changed', 'Said: $said');
  chat.close();
});

LocalFile _hello(Directory directory) {
  final file = File('${directory.path}/hello.txt')
    ..writeAsStringSync('hello from the phone');
  return LocalFile(
    id: 'hello',
    path: file.path,
    name: 'hello.txt',
    mimeType: 'text/plain',
    size: file.lengthSync(),
    read: (path) => File(path).openRead(),
  );
}

Future<void> _files() => User.withMachine((user, machine) async {
  final chat = machine.newChat('default');
  chat.send(ChatMessage(text: 'read this', files: [_hello(user.directory)]));
  await user.answered(chat);
  final message = chat.timeline.value.items.whereType<UserMessage>().single;
  expect(message.files.length == 1, 'The file is not at the message');
  chat.close();
});

Future<void> _lists() => User.withMachine((user, machine) async {
  final title = 'Tulips ${newUuidHex()}';
  final chat = machine.newChat('default');
  chat.send(const ChatMessage(text: 'something to find'));
  await user.answered(chat);
  final ref = chat.details.value.ref!;
  chat.close();
  await machine.rename(ref, title);
  await machine.setPinned(ref, pinned: true);
  final feed = machine.chats(const ChatFilter());
  await user.until(
    'it is on top of the list',
    feed.state,
    (state) =>
        state.chats.firstOrNull?.title == title && state.chats.first.isPinned,
  );
  final found = machine.chats(ChatFilter(query: title.split(' ').last));
  await user.until(
    'it is found',
    found.state,
    (state) => state.chats.any((chat) => chat.ref == ref),
  );
  found.close();
  final file = await machine.export(ref);
  expect(file.content.contains('something to find'), 'Export without text');
  await machine.setArchived(ref, archived: true);
  await user.until(
    'it left the list',
    feed.state,
    (state) => state.chats.every((chat) => chat.ref != ref),
  );
  await machine.delete(ref);
  feed.close();
});

Future<void> _books() => User.withMachine((user, machine) async {
  await user.until('agents', machine.agents.all, (all) => all.isNotEmpty);
  await machine.models.refresh(force: true);
  final models = machine.models.menu.value.options;
  expect(models.any((model) => model.id == 'mock-1'), 'Models: $models');
  final skills = machine.skills!.of('default');
  final listening = skills.changes.listen((_) {});
  await user.until('skills', skills, (all) => all.isNotEmpty);
  await listening.cancel();

  final book = machine.routines!;
  final following = book.all.changes.listen((_) {});
  final made = await book.create(
    const RoutineDraft(
      agentId: 'default',
      name: 'Water the plants',
      prompt: 'Say that the plants need water',
      timing: RunByCron('0 9 * * 1'),
    ),
  );
  await book.run(made);
  await user.until(
    'the routine ran',
    book.all,
    (all) => all.any(
      (one) => one.id == made.id && one.lastResult == RoutineResult.ok,
    ),
    limit: const Duration(seconds: 90),
  );
  await book.setEnabled(made, enabled: false);
  await user.until(
    'it is paused',
    book.all,
    (all) => all.any((one) => one.id == made.id && !one.isEnabled),
  );
  await book.delete(made);
  await user.until(
    'it is gone',
    book.all,
    (all) => all.every((one) => one.id != made.id),
  );
  await following.cancel();
});

/// The connection breaks during an answer and while a message is on its way.
Future<void> _cut() async {
  final line = await CuttableLine.to(9120);
  try {
    await User.withMachine(address: 'http://127.0.0.1:${line.port}', (
      user,
      machine,
    ) async {
      final chat = machine.newChat('default');
      chat.send(const ChatMessage(text: '[[slow]]'));
      await user.until(
        'words arrive',
        chat.timeline,
        (timeline) =>
            timeline.items.whereType<AgentReply>().any((r) => r.isLive),
      );
      line.cut();
      await user.until('it is noticed', machine.link, (link) => !link.isUp);
      chat.send(
        const ChatMessage(text: 'sent without a network'),
        mode: SendMode.afterThis,
      );
      line.restore();
      machine.retry();
      await user.until(
        'both are answered',
        chat.timeline,
        (timeline) =>
            timeline.items.whereType<AgentReply>().length == 2 &&
            !chat.details.value.isRunning,
      );
      final items = chat.timeline.value.items;
      final reply = items.whereType<AgentReply>().first;
      expect(reply.text.endsWith('word200'), 'Answer: ${reply.text}');
      expect(
        items.whereType<UserMessage>().length == 2,
        'Messages twice: $items',
      );
      chat.close();
    });
  } finally {
    await line.close();
  }
}

Future<void> _lentData() async {
  final phone = LentPhone();
  await User.withMachine(loans: phone, (user, machine) async {
    phone.lend(LentThings(data: phone));
    // The gateway looks for the tools of a phone only now and then.
    final watch = Stopwatch()..start();
    while (true) {
      final chat = machine.newChat('default');
      chat.send(const ChatMessage(text: '[[json:mobile_location {}]]'));
      await user.answered(chat);
      chat.close();
      if (phone.executed.isNotEmpty) break;
      expect(watch.elapsed.inSeconds < 90, 'The agent never got the tools');
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    expect(machine.info.value.warning == null, 'The plugin is missing');
    phone.lend(null);
    final before = phone.executed.length;
    final chat = machine.newChat('default');
    chat.send(const ChatMessage(text: '[[json:mobile_location {}]]'));
    await user.answered(chat);
    chat.close();
    expect(phone.executed.length == before, 'Used although it was taken back');
  });
}

Future<void> _lentShell() async {
  final home = Directory('${Lab.folder}/device')..createSync(recursive: true);
  final shell = BashShell(home.path);
  final phone = LentPhone();
  final bridge = phone.bridgeTo(shell);
  final order =
      '[[json:terminal ${jsonEncode({'command': 'echo device-says-hi', 'device': 'user'})}]]';
  await User.withMachine(loans: phone, (user, machine) async {
    phone.lend(LentThings(data: phone, shell: bridge));
    final watch = Stopwatch()..start();
    while (!bridge.isOffered) {
      expect(watch.elapsed.inSeconds < 20, 'The device was not accepted');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final chat = machine.newChat('default');
    chat.send(ChatMessage(text: order));
    await user.answered(chat);
    expect(shell.started.isNotEmpty, 'It did not run on the phone');
    expect(
      '${user.lastStep(chat).output}'.contains('device-says-hi'),
      'Output: ${user.lastStep(chat).output}',
    );
    phone.lend(null);
    final ran = shell.started.length;
    chat.send(ChatMessage(text: order));
    await user.answered(chat);
    expect(shell.started.length == ran, 'It ran although it was taken back');
    chat.close();
  });
  await bridge.close();
  await shell.stopBackground();
}
