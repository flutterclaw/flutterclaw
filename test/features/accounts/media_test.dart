import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/own_recognition.dart';
import 'package:flutterclaw/app/services/speech.dart';

import 'accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([AccountsSpot()]),
  ],
);
const _sound = MediaTask.transcribe;
const _pictures = MediaTask.makeImages;

Future<TestApp> _open(
  WidgetTester tester, {
  MediaSetup sound = const MediaSetup(),
  MediaSetup pictures = const MediaSetup(),
}) async {
  final app = accountsApp();
  app.thisPhone.mediaWork
    ..of(_sound).value = sound
    ..of(_pictures).value = pictures;
  await app.pump(tester, at: _list, look: tall);
  return app;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

/// The page also asks for the models of every account.
Iterable<String> _choices(TestApp app) =>
    app.thisPhone.calls.where((call) => call.contains(' by '));

Finder _says(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('it is said to which company recordings go', (tester) async {
    final app = await _open(
      tester,
      sound: const MediaSetup(providers: ['openai', 'groq']),
    );
    expect(_says(words.accountsVoiceTo('OpenAI')), findsOneWidget);
    await _tap(tester, words.accountsVoiceNotes);
    // Not on this phone, which cannot do it.
    expect(find.text(words.accountsMediaPhone), findsNothing);
    expect(find.text(words.accountsVoiceWho), findsNothing);
    await _tap(tester, words.accountsVoiceNever);
    expect(_choices(app), ['transcribe by off']);
    expect(_says(words.accountsVoiceNever), findsOneWidget);
    expect(_says(words.accountsVoiceTo('OpenAI')), findsNothing);
  });

  testWidgets('the phone can keep recordings to itself', (tester) async {
    final app = await _open(
      tester,
      sound: const MediaSetup(providers: ['openai'], hasPhone: true),
    );
    await _tap(tester, words.accountsVoiceNotes);
    expect(find.text(words.accountsMediaPhoneText), findsOneWidget);
    // Without the permission nothing would be written down.
    app.speech.obstacle = SpeechObstacle.notAllowed;
    await _tap(tester, words.accountsMediaPhone);
    expect(_choices(app), isEmpty);
    expect(find.text(words.chatNoMic), findsOneWidget);
    app.speech.obstacle = null;
    await _tap(tester, words.accountsVoiceNotes);
    await _tap(tester, words.accountsMediaPhone);
    expect(app.speech.isListening, isFalse);
    expect(_choices(app), ['transcribe by local']);
    expect(_says(words.accountsMediaPhone), findsOneWidget);
  });

  testWidgets('with TinyASR also a phone whose system cannot', (tester) async {
    final app = await _open(
      tester,
      sound: const MediaSetup(providers: ['openai']),
    );
    app.ownRecognition.state.value = const OwnRecognitionReady();
    await tester.pumpAndSettle();
    await _tap(tester, words.accountsVoiceNotes);
    await _tap(tester, words.accountsMediaPhone);
    expect(_choices(app), ['transcribe by local']);
  });

  testWidgets('it is said when the phone lacks the language', (tester) async {
    final app = accountsApp()..speech.canWriteDown = false;
    app.thisPhone.mediaWork.of(_sound).value = const MediaSetup(
      providers: ['openai'],
      hasPhone: true,
    );
    await app.pump(tester, at: _list, look: tall);
    expect(_says(words.accountsMediaPhoneLanguage), findsNothing);
    await _tap(tester, words.accountsVoiceNotes);
    expect(find.text(words.accountsMediaPhoneLanguage), findsOneWidget);
    expect(find.text(words.accountsMediaPhoneText), findsNothing);
    await tester.shoot('accounts/voice_language');
    await _tap(tester, words.accountsMediaPhone);
    // Also on the page, as long as nobody else does it.
    expect(_says(words.accountsMediaPhoneLanguage), findsOneWidget);
  });

  testWidgets('the row says when the phone could not write one down', (
    tester,
  ) async {
    final app = await _open(
      tester,
      sound: const MediaSetup(
        chosen: MediaChoice.thisPhone,
        providers: ['openai'],
        hasPhone: true,
      ),
    );
    expect(_says(words.accountsMediaPhoneMissed), findsNothing);
    app.preferences.hasMissedVoice.value = true;
    await tester.pumpAndSettle();
    expect(_says(words.accountsMediaPhoneMissed), findsOneWidget);
    await _tap(tester, words.accountsVoiceNotes);
    await _tap(tester, 'OpenAI');
    expect(app.preferences.hasMissedVoice.value, isFalse);
  });

  testWidgets('a server of the user is offered, without a promise', (
    tester,
  ) async {
    final app = accountsApp()..speech.canWriteDown = false;
    app.thisPhone.accounts.all.value = [
      ...app.thisPhone.accounts.all.value,
      accountNamed(
        'den',
        'Den',
        isConnected: true,
        isCustom: true,
        baseUrl: Uri.parse('http://192.168.1.20:4000/v1'),
      ),
    ];
    app.thisPhone.mediaWork.of(_sound).value = const MediaSetup(
      servers: ['den'],
      hasPhone: true,
    );
    await app.pump(tester, at: _list, look: tall);
    expect(_says(words.accountsVoiceToServer('Den')), findsOneWidget);
    // It comes after the server, which may do it.
    expect(_says(words.accountsMediaPhoneLanguage), findsNothing);
    await _tap(tester, words.accountsVoiceNotes);
    expect(find.text(words.accountsVoiceServer), findsOneWidget);
    await tester.shoot('accounts/voice_server');
    await tester.tap(find.widgetWithText(FcCheckRow, 'Den'));
    await tester.pumpAndSettle();
    expect(_choices(app), ['transcribe by den']);
    expect(_says(words.accountsMediaGone('Den')), findsNothing);
  });

  testWidgets('a server of the user can make the pictures', (tester) async {
    final app = accountsApp();
    app.thisPhone.accounts.all.value = [
      ...app.thisPhone.accounts.all.value,
      accountNamed(
        'den',
        'Den',
        isConnected: true,
        isCustom: true,
        baseUrl: Uri.parse('http://192.168.1.20:4000/v1'),
      ),
    ];
    app.thisPhone.mediaWork.of(_pictures).value = const MediaSetup(
      providers: ['den'],
    );
    await app.pump(tester, at: _list, look: tall);
    expect(_says(words.accountsPicturesBy('Den')), findsOneWidget);
    await _tap(tester, words.accountsPictures);
    await tester.tap(find.widgetWithText(FcCheckRow, 'Den'));
    await tester.pumpAndSettle();
    expect(_choices(app), ['makeImages by den']);
  });

  testWidgets('it is said when a chosen server can make none any more', (
    tester,
  ) async {
    final app = accountsApp();
    app.thisPhone.accounts.all.value = [
      ...app.thisPhone.accounts.all.value,
      accountNamed(
        'den',
        'Den',
        isConnected: true,
        isCustom: true,
        baseUrl: Uri.parse('http://192.168.1.20:4000/v1'),
      ),
    ];
    final setup = app.thisPhone.mediaWork.of(_pictures);
    setup.value = const MediaSetup(
      chosen: MediaChoice('den'),
      providers: ['openai'],
    );
    await app.pump(tester, at: _list, look: tall);
    expect(_says(words.accountsMediaGone('Den')), findsOneWidget);
    setup.value = const MediaSetup(
      chosen: MediaChoice('den'),
      providers: ['openai', 'den'],
    );
    await tester.pumpAndSettle();
    expect(_says(words.accountsMediaGone('Den')), findsNothing);
  });

  testWidgets('without an account that can, one is added', (tester) async {
    final app = await _open(tester);
    expect(_says(words.accountsMediaNeeds), findsNWidgets(2));
    await _tap(tester, words.accountsPictures);
    expect(find.text(words.accountsPicturesWho), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(FcSection),
        matching: find.text(words.accountsAdd),
      ),
    );
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers.last, const AddAccountCover());
    expect(_choices(app), isEmpty);
  });

  testWidgets('why a chosen company does not do it is said', (tester) async {
    await _open(
      tester,
      sound: const MediaSetup(
        chosen: MediaChoice('groq'),
        providers: ['openai'],
      ),
      pictures: const MediaSetup(
        chosen: MediaChoice('anthropic'),
        providers: ['openai'],
      ),
    );
    expect(_says(words.accountsNotConnected('Groq')), findsOneWidget);
    expect(_says(words.accountsMediaGone('Anthropic')), findsOneWidget);
  });

  testWidgets('a chosen company that does it is no trouble', (tester) async {
    await _open(
      tester,
      pictures: const MediaSetup(
        chosen: MediaChoice('openai'),
        providers: ['openai'],
      ),
    );
    expect(_says(words.accountsNotConnected('OpenAI')), findsNothing);
    expect(_says(words.accountsMediaGone('OpenAI')), findsNothing);
  });

  testWidgets('a change that fails is said, and nothing changes', (
    tester,
  ) async {
    final app = await _open(
      tester,
      pictures: const MediaSetup(providers: ['openai']),
    );
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.unreachable);
    await _tap(tester, words.accountsPictures);
    await _tap(tester, words.accountsPicturesNever);
    expect(
      app.thisPhone.mediaWork.of(_pictures).value.chosen,
      MediaChoice.automatic,
    );
    expect(
      find.widgetWithText(FcRow, words.accountsPicturesNever),
      findsNothing,
    );
  });

  group('the model that makes the pictures', () {
    Place account(String id) => Place(
      covers: [
        SettingsCover([const AccountsSpot(), AccountSpot(id)]),
      ],
    );

    testWidgets('is named, and another one is chosen with the same key', (
      tester,
    ) async {
      final app = paintingApp();
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, words.accountsPictures);
      expect(
        _says(words.accountsMediaNow('GPT Image 2.6 Flare', 'OpenAI')),
        findsWidgets,
      );
      expect(find.text(words.accountsPerPicture(r'$0.04')), findsOneWidget);
      // Not all of them at once.
      expect(find.text('Other 5'), findsNothing);
      await _tap(tester, words.accountsMediaMore);
      expect(find.text('Other 5'), findsOneWidget);
      await _tap(tester, 'GPT Image 2.6 Sunburst');
      expect(_choices(app), [
        'makeImages by openai with gpt-image-2.6-sunburst',
      ]);
      expect(
        _says(words.accountsMediaNow('GPT Image 2.6 Sunburst', 'OpenAI')),
        findsOneWidget,
      );
      await _tap(tester, words.accountsPictures);
      final chosen = tester
          .widgetList<FcCheckRow>(find.byType(FcCheckRow))
          .where((row) => row.selected);
      expect(chosen.single.title, 'GPT Image 2.6 Sunburst');
    });

    testWidgets('is on the page of its account', (tester) async {
      final app = paintingApp();
      await app.pump(tester, at: account('openai'), look: tall);
      expect(find.text(words.accountsAlso), findsOneWidget);
      expect(find.text('GPT Image 2.6 Flare'), findsOneWidget);
      await _tap(tester, words.accountsPictures);
      await _tap(tester, 'GPT Image 2.6 Sunburst');
      expect(find.text('GPT Image 2.6 Sunburst'), findsOneWidget);
    });

    testWidgets('an account that could do it says so', (tester) async {
      await paintingApp().pump(tester, at: account('xai'), look: tall);
      expect(
        find.text(words.accountsMediaCould('Grok Imagine Image 2.0')),
        findsOneWidget,
      );
      expect(find.text(words.accountsVoiceNotes), findsNothing);
    });

    testWidgets('one that only chats says nothing of it', (tester) async {
      await paintingApp().pump(tester, at: account('anthropic'), look: tall);
      expect(find.text(words.accountsAlso), findsNothing);
    });

    testWidgets('a ChatGPT plan leads to a key', (tester) async {
      final app = accountsApp();
      app.thisPhone.accounts.all.value = [
        accountNamed('chatgpt', 'ChatGPT', isConnected: true),
      ];
      await app.pump(tester, at: account('chatgpt'), look: tall);
      expect(find.text(words.accountsNotInPlan), findsOneWidget);
      await _tap(tester, words.accountsPictures);
      expect(_says(words.accountsPicturesPlan), findsOneWidget);
      await _tap(tester, words.accountsMediaKey);
      expect(app.navigator.place.covers.last, const AddAccountCover('openai'));
    });

    testWidgets('disconnecting its account says who makes them then', (
      tester,
    ) async {
      final app = paintingApp();
      final setup = app.thisPhone.mediaWork.of(_pictures);
      setup.value = MediaSetup(
        chosen: const MediaChoice('openai'),
        providers: const ['openai'],
        offers: painters,
        inUse: painters.last,
      );
      await app.pump(tester, at: account('openai'), look: tall);
      await _tap(tester, words.accountsDisconnect);
      expect(_says(words.accountsDisconnectPictures), findsOneWidget);
    });
  });
}
