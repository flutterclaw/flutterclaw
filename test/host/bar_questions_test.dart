import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart' show ScreenBarLabels, ScreenQuestion;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/host/notices/notice_center.dart';

import 'notices_test.dart' show Office, approval, colors, question;

/// An agent of this phone operates another app, and has to ask.
void main() {
  late Office office;

  Future<void> open([Preferences? preferences]) async {
    office = Office(preferences: preferences);
    addTearDown(office.close);
    office.attach();
    await office.screen.showControlBar(
      agentName: 'Molty',
      step: '',
      labels: ScreenBarLabels(stop: '', goOn: '', paused: '', asking: ''),
    );
  }

  ScreenQuestion? shown() => office.screen.question;
  List<String> buttons() => [for (final button in shown()!.buttons) button.id];

  test('is asked on the bar, and the answer arrives once', () async {
    await open();
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    expect(shown()!.title, 'Molty wants to run a command');
    expect(shown()!.text, 'git push origin main');
    expect(buttons(), ['allow', 'deny', 'open']);
    expect(
      [for (final button in shown()!.buttons) button.opensApp],
      [false, false, true],
    );
    // Whoever does not look at the screen hears of it as well.
    expect(office.shown, hasLength(1));

    office.screen.answer('allow');
    await pumpEventQueue();
    expect(office.here.calls, ['decide once']);
    expect(shown(), isNull);
    expect(office.shown, isEmpty);
  });

  test('is taken back when it was answered elsewhere', () async {
    await open();
    final first = approval(office.here);
    office.here
      ..addAsk(first)
      ..addAsk(approval(office.here, id: '9', action: 'rm notes'));
    await pumpEventQueue();
    expect(shown()!.id, '7');
    office.here.removeAsk(first);
    await pumpEventQueue();
    expect(shown()!.id, '9');
  });

  test('never for another machine, and not while the app shows it', () async {
    await open();
    office.studio.addAsk(approval(office.studio));
    await pumpEventQueue();
    expect(shown(), isNull);

    office.here.addAsk(approval(office.here));
    office.isOpen = true;
    await pumpEventQueue();
    expect(shown(), isNull);
    office.isOpen = false;
    await pumpEventQueue();
    expect(shown()!.id, '7');
  });

  test('one of the choices is an answer', () async {
    await open();
    office.here.addAsk(question(office.here, colors));
    await pumpEventQueue();
    expect(buttons(), ['choice:0', 'choice:1', 'open']);
    office.screen.answer('choice:1');
    await pumpEventQueue();
    expect(office.here.calls, ['answer']);
  });

  const free = Question(id: 'q', text: 'When?');

  test('an answer is written there, and belongs to that question', () async {
    await open();
    office.here.addAsk(question(office.here, free));
    await pumpEventQueue();
    expect(shown()!.reply!.hint, 'Your answer');
    expect(shown()!.reply!.draft, isEmpty);
    expect(buttons(), ['open']);
    office.here.nextTrouble = const Trouble(TroubleKind.offline);
    office.screen.answer('reply', text: 'At eight');
    await pumpEventQueue();
    // It did not arrive, and nobody has to write it again.
    expect(shown()!.reply!.draft, 'At eight');
    office.screen.answer('reply', text: 'At nine');
    await pumpEventQueue();
    expect(office.here.calls, ['answer', 'answer']);
    expect(shown(), isNull);
    office.here.addAsk(
      QuestionAsk(
        id: '9',
        chat: approval(office.here).chat,
        questions: const [free],
      ),
    );
    await pumpEventQueue();
    expect(shown()!.reply!.draft, isEmpty);
  });

  test('a secret is never written there, nor anything while locked', () async {
    await open();
    office.here.addAsk(
      question(
        office.here,
        const Question(id: 'q', text: 'Your PIN?', isSecret: true),
      ),
    );
    await pumpEventQueue();
    expect(shown()!.reply, isNull);
    expect(buttons(), ['open']);
    await office.close();
    final preferences = Preferences.inMemory()..isLocked.value = true;
    await open(preferences);
    office.here.addAsk(question(office.here, free));
    await pumpEventQueue();
    expect(shown()!.reply, isNull);
  });

  test('leads to the chat for the rest', () async {
    await open();
    final places = <Place>[];
    office.center.opened.listen(places.add);
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    office.screen.answer('open');
    await pumpEventQueue();
    expect(places.single.destination, Destination.chats);
    expect(office.here.calls, isEmpty);
  });

  test('what cannot be seen as a whole is allowed in the app', () async {
    await open();
    office.here.addAsk(approval(office.here, action: 'long ' * 200));
    await pumpEventQueue();
    expect(buttons(), ['deny', 'open']);
  });

  test('says nothing where nothing may be shown, and asks who it is', () async {
    final preferences = Preferences.inMemory();
    preferences.flag(NoticeCenter.contentSetting, or: true).value = false;
    preferences.isLocked.value = true;
    await open(preferences);
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    expect(shown()!.title, 'Molty is waiting for you');
    expect(shown()!.text, isEmpty);
    expect(buttons(), ['deny', 'open']);
  });

  test('a lock that came meanwhile counts', () async {
    await open();
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    office.preferences.isLocked.value = true;
    office.screen.answer('allow');
    await pumpEventQueue();
    expect(office.here.calls, isEmpty);
    expect(buttons(), ['deny', 'open']);
  });

  test('is asked again when the answer did not arrive', () async {
    await open();
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    office.here.nextTrouble = const Trouble(TroubleKind.offline);
    office.screen.answer('deny');
    await pumpEventQueue();
    expect(shown()!.id, '7');
    office.screen.answer('deny');
    await pumpEventQueue();
    expect(office.here.calls, ['decide deny', 'decide deny']);
    expect(shown(), isNull);
  });

  test('without a bar there is the notification', () async {
    await open();
    await office.screen.hideControlBar();
    office.here.addAsk(approval(office.here));
    await pumpEventQueue();
    expect(shown(), isNull);
    expect(office.shown, hasLength(1));
  });
}
