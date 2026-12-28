// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart';

import 'support.dart';

const _picture =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhg'
    'GAWjR9awAAAABJRU5ErkJggg==';

extension on ChatHandle {
  List<TimelineItem> get items => timeline.value.items;

  List<AgentReply> get replies => [...items.whereType<AgentReply>()];

  String get shown => [
    for (final item in items)
      switch (item) {
        UserMessage(:final text) => 'USER $text',
        AgentReply(:final text, :final live) => 'AGENT ${live?.text ?? text}',
        Work(:final entries) =>
          'WORK ${entries.whereType<ToolStep>().map((s) => '${s.tool} ${s.output}')}',
        SideItem(:final ask, :final state) =>
          'SIDE $ask ${state is SideAnswered ? state.text : state.runtimeType}',
        _ => '${item.runtimeType}',
      },
  ].join('\n');

  Future<void> says(String text) => until(
    '"$text"',
    () => replies.any((r) => !r.isLive && r.text.contains(text)),
    shown: () => 'in:\n$shown',
  );

  Future<ApprovalAsk> asks(String command) async {
    late ApprovalAsk ask;
    await until('a request for $command', () {
      final open = items.whereType<AskItem>().where(
        (item) => item.state is AskOpen && item.ask is ApprovalAsk,
      );
      if (open.isEmpty) return false;
      ask = open.last.ask as ApprovalAsk;
      return true;
    });
    return ask;
  }
}

/// Chats with the gateway as the screens do, and watches from [other].
Future<void> checkChats(Report report, Machine machine, Machine other) async {
  final chat = machine.newChat('main')..isVisible = true;
  void say(String text) => chat.send(ChatMessage(text: text));

  await report.part('version, agents and models', () async {
    await machine.agents.refresh();
    await machine.models.refresh();
    check(machine.agents.all.value.any((a) => a.isDefault), 'no agent');
    final menu = machine.models.menu.value;
    check(menu.options.length == 2, menu.options.map((m) => m.id));
    return '${machine.info.value.version}, '
        '${machine.agents.all.value.map((a) => a.id).join()}, '
        '${menu.options.map((m) => m.id).join(' ')}';
  });
  await report.part('new chat, streamed reply', () async {
    var parts = 0;
    final watch = chat.timeline.changes.listen((timeline) {
      if (timeline.items.any((i) => i is AgentReply && i.isLive)) parts++;
    });
    say('hello');
    await chat.says('Mock reply to: hello');
    await watch.cancel();
    check(parts > 0, 'It came at once.');
    check(chat.replies.length == 1, chat.shown);
    return null;
  });
  await report.part('markdown and thinking', () async {
    say('[[markdown]]');
    await chat.says("void main() => print('hi');");
    say('[[reason]]');
    await chat.says('The answer is 42.');
    return null;
  });
  await report.part('permission once, denied', () async {
    say('[[tool exec {"command":"echo ran-once"}]]');
    final ask = await chat.asks('ran-once');
    check('${ask.action}${ask.content}'.contains('ran-once'), ask.action);
    await chat.decide(ask, ApprovalChoice.once);
    await chat.says('Tool said: ran-once');
    say('[[tool exec {"command":"echo never-ran"}]]');
    await chat.decide(await chat.asks('never-ran'), ApprovalChoice.deny);
    await until('the end', () => !chat.details.value.isRunning);
    check(!chat.shown.contains('Tool said: never-ran'), chat.shown);
    return ask.choices.map((c) => c.name).join(' ');
  });
  await report.part('permission always', () async {
    say('[[tool exec {"command":"/bin/uname -s"}]]');
    final ask = await chat.asks('uname');
    if (!ask.choices.contains(ApprovalChoice.always)) {
      await chat.decide(ask, ApprovalChoice.deny);
      return 'not offered by the gateway: ${ask.choices.map((c) => c.name)}';
    }
    await chat.decide(ask, ApprovalChoice.always);
    await chat.says('Tool said: Linux');
    final before = chat.items.whereType<AskItem>().length;
    say('[[tool exec {"command":"/bin/uname -s"}]] again');
    await until(
      'the second answer',
      () =>
          chat.replies
              .where((r) => r.text.contains('Tool said: Linux'))
              .length ==
          2,
    );
    check(chat.items.whereType<AskItem>().length == before, 'It asked again.');
    return null;
  });
  await report.part('stop', () async {
    await until('the end', () => !chat.details.value.isRunning);
    say('[[slow]] a story');
    await until('some words', () => chat.shown.contains('word5 '));
    await chat.stop();
    await until('the end', () => !chat.details.value.isRunning);
    check(chat.replies.last.end == ReplyEnd.stopped, chat.replies.last.end);
    return null;
  });
  await report.part('picture', () async {
    final file = File('${Directory.systemTemp.path}/our-square.png')
      ..writeAsBytesSync(base64Decode(_picture));
    chat.send(
      ChatMessage(
        text: '[[pictures]]',
        files: [
          LocalFile(
            id: 'square',
            name: 'square.png',
            mimeType: 'image/png',
            path: file.path,
            size: file.lengthSync(),
            read: (path) => File(path).openRead(),
          ),
        ],
      ),
    );
    await chat.says('I see 1 picture(s).');
    final sent = chat.items.whereType<UserMessage>().last;
    check(sent.files.length == 1, chat.shown);
    return null;
  });
  await report.part('model change', () async {
    final options = machine.models.menu.value.options;
    final next = options.firstWhere((m) => m.id.contains('reasoning'));
    await chat.setModel(next);
    say('with another model');
    await chat.says('Mock reply to: with another model');
    check('${chat.details.value.modelId}'.contains('reasoning'));
    return null;
  });

  final ref = chat.details.value.ref!;
  final watcher = other.openChat(ref.agentId, ref.chatId)..isVisible = true;
  await report.part('history and a second client', () async {
    await until(
      'the history',
      () => watcher.timeline.value.state == TimelineState.current,
    );
    await watcher.says('Mock reply to: with another model');
    watcher.send(const ChatMessage(text: 'from the second'));
    await chat.says('Mock reply to: from the second');
    check(
      chat.items
              .whereType<UserMessage>()
              .where((m) => m.text == 'from the second')
              .length ==
          1,
      chat.shown,
    );
    return null;
  });
  await report.part('questions on the side', () async {
    List<SideItem> sides(ChatHandle of) => [...of.items.whereType<SideItem>()];
    String told() => 'in:\n${chat.shown}\nand:\n${watcher.shown}';
    final before = chat.items.whereType<UserMessage>().length;
    say('[[slow]] another story');
    await until('some words', () => chat.shown.contains('word5 '));
    final reply = await chat.run('/btw what was my first word');
    check(reply is CommandDone, reply.runtimeType);
    check(sides(chat).single.state is SideWaiting, 'It does not wait.');
    await until(
      'the answer',
      () => sides(chat).single.state is! SideWaiting,
      shown: told,
    );
    final answer = sides(chat).single.state;
    check(answer is SideAnswered && answer.text.isNotEmpty, told());
    check(chat.details.value.isRunning, 'The turn has ended.');
    await until(
      'the second client sees it',
      () => sides(watcher).isNotEmpty,
      shown: told,
    );
    await until('the end', () => !chat.details.value.isRunning);
    await chat.says('word299');
    // Without a turn beside it.
    await chat.run('/side and my last');
    await until(
      'the second answer',
      () => sides(chat).last.state is SideAnswered,
      shown: told,
    );
    check(sides(chat).length == 2, told());
    check(!chat.details.value.isRunning, 'It seems to work.');
    check(chat.items.whereType<UserMessage>().length == before + 1, told());
    return (answer as SideAnswered).text.split('\n').first;
  });
  await report.part(
    'a question with a picture, and as the beginning',
    () async {
      final file = File('${Directory.systemTemp.path}/aside.png')
        ..writeAsBytesSync(base64Decode(_picture));
      final before = chat.items.whereType<UserMessage>().length;
      say('[[slow]] one more story');
      await until('some words', () => chat.details.value.isRunning);
      chat.send(
        ChatMessage(
          text: '/btw what is in it',
          files: [
            LocalFile(
              id: 'aside',
              name: 'aside.png',
              mimeType: 'image/png',
              path: file.path,
              size: file.lengthSync(),
              read: (path) => File(path).openRead(),
            ),
          ],
        ),
      );
      SideItem last(ChatHandle of) => of.items.whereType<SideItem>().last;
      await until(
        'its answer',
        () =>
            last(chat).ask == 'what is in it' &&
            last(chat).state is SideAnswered,
        shown: () => 'in:\n${chat.shown}',
      );
      await until('the end', () => !chat.details.value.isRunning);
      check(
        chat.items.whereType<UserMessage>().length == before + 1,
        'It is in the chat:\n${chat.shown}',
      );
      final fresh = machine.newChat('main');
      await fresh.run('/btw who are you');
      await until(
        'what became of it',
        () =>
            fresh.items.whereType<SideItem>().isNotEmpty &&
            last(fresh).state is! SideWaiting,
        shown: () => 'in:\n${fresh.shown}',
      );
      check(fresh.items.length == 1, fresh.shown);
      final said = fresh.shown;
      fresh.close();
      return said;
    },
  );
  await report.part('list, rename, pin, archive', () async {
    final feed = machine.chats(const ChatFilter());
    ChatSummary? row() =>
        feed.state.value.chats.where((c) => c.ref == ref).firstOrNull;
    await until(
      'it is in the list',
      () => row() != null,
      shown: () => '$ref: ${feed.state.value.chats.map((c) => c.ref)}',
    );
    await machine.rename(ref, 'My story');
    await until('its new name', () => row()?.title == 'My story');
    await machine.setPinned(ref, pinned: true);
    await until('it is pinned', () => row()?.isPinned ?? false);
    feed.close();
    return null;
  });
  await report.part('compact and commands', () async {
    final commands = await chat.commands();
    check(commands.length > 5, commands.length);
    await chat.compact();
    return '${commands.length} commands';
  });
  await report.part('reset', () async {
    final reply = await chat.run('/reset');
    if (reply is CommandDone) {
      await until(
        'an empty chat',
        () => !chat.shown.contains('ran-once'),
        shown: () => chat.shown,
      );
    }
    return reply.runtimeType;
  });
  await report.part('routines', () => _routines(machine));
  await report.part('skills', () async {
    final skills = machine.skills!;
    final list = skills.of('main');
    await skills.refresh('main');
    final all = list.value;
    check(all.isNotEmpty, 'none');
    return all.length;
  });
  await report.part('delete', () async {
    watcher.close();
    await machine.delete(ref);
    chat.close();
    return null;
  });
}

Future<Object?> _routines(Machine machine) async {
  final book = machine.routines!;
  final routine = await book.create(
    const RoutineDraft(
      agentId: 'main',
      name: 'Morning',
      prompt: 'say good morning',
      timing: RunEvery(Duration(hours: 1)),
    ),
  );
  await book.run(routine);
  late List<RoutineRun> runs;
  await until('a run', () async {
    runs = await book.runs(routine);
    return runs.any((run) => run.result == RoutineResult.ok);
  });
  await book.setEnabled(routine, enabled: false);
  await book.refresh();
  final off = book.all.value.firstWhere((r) => r.id == routine.id);
  check(!off.isEnabled, 'still on');
  await book.delete(off);
  return runs.first.summary;
}

/// A message for a gateway that is away, and the time after.
Future<void> checkRestart(Report report, Machine machine) async {
  await report.part('restart of the gateway', () async {
    final chat = machine.newChat('main');
    chat.send(const ChatMessage(text: 'before'));
    await chat.says('Mock reply to: before');
    final away = Process.run(Platform.environment['OPENCLAW_STOP']!, const []);
    await until('the link is gone', () => !machine.link.value.isUp);
    await away;
    chat.send(const ChatMessage(text: 'while it was away'));
    await Process.run(Platform.environment['OPENCLAW_START']!, const []);
    await until('the link is back', () => machine.link.value.isUp);
    await chat.says('Mock reply to: while it was away');
    final copies = chat.items.whereType<UserMessage>().where(
      (m) => m.text == 'while it was away',
    );
    check(copies.length == 1, chat.shown);
    chat.close();
    return null;
  });
}
