import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_native/fc_native.dart' show PillPhase;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/host/notices/work_pill.dart';

import 'notices_test.dart' show Office, approval, timed;

/// An agent of this phone works while the user is in another app.
void main() {
  void work(FakeChat chat, String tool, {List<String> before = const []}) =>
      chat.put(
        Work(
          id: 'w',
          isRunning: true,
          entries: [
            for (final (index, name) in before.indexed)
              ToolStep(id: 'b$index', tool: name, state: StepState.done),
            ToolStep(id: 't', tool: tool, state: StepState.running),
          ],
        ),
      );

  FakeChat begin(Office office, [String id = 'c1']) =>
      office.here.addChat(chatId: id)
        ..update(isRunning: true, runningSince: office.time);

  timed('it appears when the work takes a while, with what was before', (
    tester,
    office,
  ) async {
    final chat = begin(office);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    work(chat, 'web_search', before: ['read_file', 'read_file', 'write_file']);
    await tester.pump(const Duration(seconds: 3));
    expect(office.pill.shown, isNull);
    // Nothing changes meanwhile.
    await tester.pump(const Duration(seconds: 1));
    final pill = office.pill.shown!;
    expect(pill.agent, 'Molty');
    expect(pill.step, office.phone.runs.values.single.step);
    expect(pill.phase, PillPhase.working);
    expect(pill.earlier, hasLength(2));
    expect(pill.payload, office.phone.runs.values.single.payload);

    chat.update(isRunning: false);
    await tester.pump(const Duration(seconds: 1));
    expect(office.pill.shown, isNull);
    expect(office.pill.ended.single.phase, PillPhase.done);
    expect(office.pill.ended.single.step, 'Done');
  });

  timed('a short answer has none', (tester, office) async {
    final chat = begin(office);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 3));
    chat.update(isRunning: false);
    office.center.busyChanged(isBusy: false);
    await tester.pump(const Duration(seconds: 5));
    expect(office.pill.shown, isNull);
    expect(office.pill.ended, isEmpty);
  });

  timed('what already takes long is there when the user leaves, and gone when '
      'they come', (tester, office) async {
    begin(office);
    office
      ..isForeground = true
      ..attach()
      ..center.busyChanged(isBusy: true);
    office.time = office.time.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 1));
    expect(office.pill.shown, isNull);
    office.isOpen = false;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(office.pill.shown, isNotNull);
    office.isOpen = true;
    await tester.pump(const Duration(seconds: 1));
    expect(office.pill.shown, isNull);
    // They see in the app how it goes on.
    expect(office.pill.ended, isEmpty);
  });

  timed('swiped away it stays away for this work', (tester, office) async {
    final chat = begin(office);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 5));
    office.pill.swipe();
    await tester.pump();
    work(chat, 'web_search');
    await tester.pump(const Duration(seconds: 5));
    expect(office.pill.shown, isNull);
    // The notification is another thing.
    expect(office.phone.runs, hasLength(1));

    office.isOpen = true;
    await tester.pump(const Duration(seconds: 1));
    office.isOpen = false;
    await tester.pump(const Duration(seconds: 6));
    expect(office.pill.shown, isNull);

    chat.update(isRunning: false);
    await tester.pump(const Duration(seconds: 1));
    office.time = office.time.add(const Duration(minutes: 1));
    chat.update(isRunning: true, runningSince: office.time);
    await tester.pump(const Duration(seconds: 6));
    expect(office.pill.shown, isNotNull);
  });

  timed('it does without the notification', (tester, office) async {
    final chat = begin(office);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 1));
    office.phone.hideRun(office.phone.runs.keys.single);
    work(chat, 'web_search');
    await tester.pump(const Duration(seconds: 5));
    expect(office.phone.runs, isEmpty);
    expect(office.pill.shown, isNotNull);
  });

  timed('the next work follows when one ends', (tester, office) async {
    final chats = {
      for (final id in ['c1', 'c2']) id: begin(office, id),
    };
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 6));
    final before = office.pill.shown!.id;
    final first = chats.keys.singleWhere(before.contains);
    chats[first]!.update(isRunning: false);
    await tester.pump(const Duration(seconds: 2));
    expect(office.pill.ended.single.id, before);
    expect(office.pill.shown!.id, contains(first == 'c1' ? 'c2' : 'c1'));
  });

  timed('it says that the agent waits, and keeps quiet when it has to', (
    tester,
    office,
  ) async {
    office.preferences.flag('settings.lockScreenContent', or: true).value =
        false;
    final chat = begin(office);
    work(chat, 'web_search', before: ['read_file']);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 5));
    expect(office.pill.shown!.step, 'Molty is working');
    expect(office.pill.shown!.earlier, isEmpty);
    office.here.addAsk(approval(office.here));
    await tester.pump(const Duration(seconds: 2));
    expect(office.pill.shown!.phase, PillPhase.needsYou);
    expect(office.pill.shown!.step, 'Molty is waiting for you');
  });

  timed('nobody sees it who switched it off', (tester, office) async {
    office.preferences.flag(PillDisplay.setting, or: true).value = false;
    begin(office);
    office
      ..attach()
      ..center.busyChanged(isBusy: true);
    await tester.pump(const Duration(seconds: 6));
    expect(office.pill.shown, isNull);
    expect(office.phone.runs, hasLength(1));
  });
}
