import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/recordings.dart';
import 'package:flutterclaw/features/chat/views/line_view.dart';

import 'support.dart';

const _voice = FakeFile(
  id: 'voice',
  name: 'Voice message 1.m4a',
  mimeType: 'audio/mp4',
  duration: Duration(seconds: 90),
);

/// One that waits in the message field.
const _heard = FakeFile(
  id: 'heard',
  name: 'Voice message 2.m4a',
  mimeType: 'audio/mp4',
  duration: Duration(seconds: 20),
);

/// To look for more: `--dart-define=FIRST=200 --dart-define=SEEDS=50`.
const _seeds = int.fromEnvironment('SEEDS', defaultValue: 2);
const _first = int.fromEnvironment('FIRST', defaultValue: 100);
const _steps = int.fromEnvironment('STEPS', defaultValue: 45);

List<TimelineItem> _turns(String of, int count) => [
  for (var i = 0; i < count; i++) ...[
    UserMessage(
      id: '$of-q$i',
      text: 'Question $i about the garden?',
      files: [if (i == count - 1) _voice],
    ),
    AgentReply(
      id: '$of-a$i',
      text:
          'Answer **$i**: water it twice a week, early and not at noon, or the '
          'leaves burn.\n\n- early\n- not at noon\n\n```dart\nfinal a = $i;\n'
          '${'print(a);\n' * (i % 7 * 6)}```\n\nThat is all about it.',
    ),
  ],
];

/// One user and one agent who do things in an order nobody has planned.
final class _Walk {
  _Walk(this.tester, this.app, this.look, int seed)
    : chance = math.Random(seed);

  final WidgetTester tester;
  final TestApp app;
  final FcLook look;
  final math.Random chance;
  final List<String> log = [];

  late final a = app.chatNamed('Trip to Lisbon');
  late final b = app.machine.addChat(title: 'Another');
  late FakeChat here = a;
  final written = <FakeChat, String>{};
  final live = <FakeChat, LiveText>{};

  /// Chats in whose message field a recording waits.
  final files = <FakeChat>{};
  var isUpright = true;
  var hasKeyboard = false;
  var count = 0;

  FakeChat get chat => here;

  ScrollPosition get place => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(FcTranscript),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  /// The list, unless its middle is under a bar or the composer.
  Finder get list => find.byType(FcTranscript).hitTestable();

  bool get isAtEnd => place.maxScrollExtent - place.pixels < 1;

  Map<String, double> tops() => {
    for (final element in find.byType(LineView).evaluate())
      if (element.widget case final LineView view)
        view.line.id: (element.renderObject! as RenderBox)
            .localToGlobal(Offset.zero)
            .dy,
  };

  Future<void> rest([int ms = 700]) async {
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// What the agent does while the user reads must not move anything.
  Future<void> quietly(Future<void> Function() happen) async {
    final wasAtEnd = isAtEnd;
    final before = tops();
    final top = look.padding.top + 60;
    final shown = before.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final next = shown.indexWhere((e) => e.value > top);
    // A reply that grows at the top of the screen moves what is below it.
    final isGrowing = next > 0 && shown[next - 1].key.startsWith('live');
    final read = next < 0 ? null : shown[isGrowing ? next - 1 : next];
    await happen();
    await rest(300);
    if (wasAtEnd) {
      await rest();
      expect(isAtEnd, isTrue, reason: 'left the end: $log');
    } else if (read != null && read.value < place.viewportDimension) {
      final now = tops()[read.key];
      if (now != null || !read.key.startsWith('start')) {
        expect(now, isNotNull, reason: '${read.key} went: $log');
        expect(
          now,
          moreOrLessEquals(read.value, epsilon: 1),
          reason: '${read.key} moved: $log',
        );
      }
    }
  }

  late final Map<String, Future<void> Function()> steps = {
    'words': () => quietly(() async {
      final text = live[chat] ??= () {
        final text = LiveText('It ');
        chat
          ..update(isRunning: true, runningSince: DateTime.now())
          ..add(AgentReply(id: 'live ${count++}', live: text));
        return text;
      }();
      for (var i = 0; i < 5; i++) {
        text.add('goes **on** and on.\n\n${i == 3 ? '```\ncode\n' : ''}');
        await tester.pump(const Duration(milliseconds: 100));
        if (i == 3) text.add('```\n\n');
      }
    }),
    'end of words': () => quietly(() async {
      final text = live.remove(chat);
      if (text == null) return;
      final item = chat.items.lastWhere(
        (one) => one is AgentReply && one.live == text,
      );
      text.finish();
      chat
        ..put(AgentReply(id: item.id, text: text.text))
        ..update(isRunning: false);
    }),
    'message': () => quietly(() async {
      chat.add(
        AgentReply(id: 'new ${count++}', text: 'Something new.\n\nAnd more.'),
      );
    }),
    'up': () async {
      if (list.evaluate().isEmpty) return;
      await tester.drag(list, const Offset(0, 400));
      await rest();
    },
    'down': () async {
      if (list.evaluate().isEmpty) return;
      await tester.drag(list, const Offset(0, -300));
      await rest();
    },
    'fling': () async {
      if (list.evaluate().isEmpty) return;
      await tester.fling(list, const Offset(0, 300), 2000);
      await rest(300);
      // And catch it.
      if (list.evaluate().isNotEmpty) {
        await tester.tapAt(tester.getCenter(list));
      }
      await rest(1500);
    },
    'type': () async {
      // The field is covered then.
      if (app.speech.isListening) return;
      final text = '${written[chat] ?? ''}word${count++} ';
      await tester.enterText(field(), text);
      written[chat] = text;
      await tester.pump();
    },
    'play': () async {
      final button = find.bySemanticsLabel('Play, Voice message 1');
      if (button.hitTestable().evaluate().isEmpty) return;
      await tester.tap(button.hitTestable().first, warnIfMissed: false);
      await rest(200);
    },
    'attach': () async {
      if (files.contains(chat) || app.speech.isListening) return;
      app.outside.chosen = const [_heard];
      final plus = find.bySemanticsLabel('Add').hitTestable();
      if (plus.evaluate().isEmpty) return;
      await tester.tap(plus);
      await rest();
      await tester.tap(find.text('Files'));
      await rest();
      files.add(chat);
      final button = find.bySemanticsLabel('Play, Voice message 2');
      expect(button, findsOne, reason: 'attach: $log');
      if (button.hitTestable().evaluate().isEmpty) return;
      await tester.tap(button);
      await rest(100);
      expect(app.recordings.now.value?.fileId, 'heard', reason: '$log');
    },
    'remove': () async {
      final cross = find
          .bySemanticsLabel('Remove, Voice message 2')
          .hitTestable();
      if (cross.evaluate().isEmpty) return;
      await tester.tap(cross);
      await rest();
      files.remove(chat);
    },
    'dictate': () async {
      final mic = find.bySemanticsLabel('Dictate').hitTestable();
      if (mic.evaluate().isEmpty) return;
      await tester.tap(mic);
      await rest(300);
      if (!app.speech.isListening) return;
      if (hasKeyboard) await steps['keyboard']!();
      app.speech.listening!.text.value = 'said${count++}';
      await rest(200);
    },
    'end of dictation': () async {
      if (!app.speech.isListening) return;
      await said(() => tester.tap(find.bySemanticsLabel('Stop dictating')));
    },
    'keyboard': () async {
      // It goes away with the field.
      if (app.speech.isListening && !hasKeyboard) return;
      await quietly(() async {
        hasKeyboard = !hasKeyboard;
        for (var i = 0; i <= 6; i++) {
          final share = hasKeyboard ? i / 6 : 1 - i / 6;
          tester.view.viewInsets = FakeViewPadding(
            bottom:
                share * (isUpright ? 300 : 210) * tester.view.devicePixelRatio,
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
      });
    },
    'turn': () async {
      final wasAtEnd = isAtEnd;
      final size = tester.view.physicalSize;
      tester.view.physicalSize = size.flipped;
      isUpright = !isUpright;
      if (hasKeyboard) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: (isUpright ? 300 : 210) * tester.view.devicePixelRatio,
        );
      }
      await rest();
      if (wasAtEnd) expect(isAtEnd, isTrue, reason: 'turned: $log');
    },
    'elsewhere': () async {
      final other = here == a ? b : a;
      await said(() async {
        app.navigator.go(Destination.chats, [ChatSpot(other.ref)]);
        await rest();
      });
      expect(app.recordings.now.value, isNull, reason: 'plays on: $log');
      here = other;
    },
    'away': () async {
      await said(() async {
        app.navigator.go(Destination.chats, const []);
        await rest();
      });
      expect(app.recordings.now.value, isNull, reason: 'plays on: $log');
      final text = live[chat];
      text?.add('More while nobody looks. ');
      await rest(200);
      app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
      await rest();
    },
    'home': () async {
      await said(() async {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await rest(200);
      });
      live[chat]?.add('More in the background. ');
      await rest(200);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await rest(300);
    },
    'button': () async {
      final jump = find.byWidgetPredicate(
        (one) => one.runtimeType.toString() == 'JumpButton',
      );
      if (jump.hitTestable().evaluate().isEmpty) return;
      await tester.tap(jump, warnIfMissed: false);
      await rest();
      expect(isAtEnd, isTrue, reason: 'the button: $log');
    },
    'send': () async {
      final send = find.bySemanticsLabel('Send').hitTestable();
      final hasDraft = (written[chat] ?? '').isNotEmpty || files.contains(chat);
      if (!hasDraft || send.evaluate().isEmpty) return;
      final sent = chat.sent.length;
      await tester.tap(send);
      await rest(1000);
      expect(chat.sent.length, sent + 1, reason: 'send: $log');
      expect(chat.sent.last.text.trim(), (written[chat] ?? '').trim());
      expect(chat.sent.last.files, hasLength(files.remove(chat) ? 1 : 0));
      written[chat] = '';
      expect(isAtEnd, isTrue, reason: 'sent: $log');
    },
  };

  /// After [happen] the words that were heard are in the message.
  Future<void> said(Future<void> Function() happen) async {
    final wasListening = app.speech.isListening;
    final words = app.speech.listening?.text.value ?? '';
    final from = here;
    await happen();
    await rest(100);
    if (!wasListening) return;
    expect(app.speech.isListening, isFalse, reason: 'hears on: $log');
    final before = (written[from] ?? '').trimRight();
    written[from] = '$before $words'.trim();
  }

  void check() {
    expect(tester.takeException(), isNull, reason: '$log');
    String plain(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!app.speech.isListening) {
      expect(
        find.byType(EditableText),
        findsWidgets,
        reason: 'no field to write in: $log',
      );
      expect(
        plain(tester.written),
        plain(written[chat] ?? ''),
        reason: 'the text: $log',
      );
      expect(
        find.bySemanticsLabel('Remove, Voice message 2'),
        files.contains(chat) ? findsOne : findsNothing,
        reason: 'the file: $log',
      );
    }
    // Whatever plays has a button that stops it.
    if (app.recordings.now.value case Playing(fileId: 'heard')) {
      expect(
        files.contains(chat) ||
            chat.sent.any((one) => one.files.contains(_heard)),
        isTrue,
        reason: 'plays without a button: $log',
      );
    }
  }

  Future<void> run() async {
    a.show(Timeline(items: _turns('a', 12), state: TimelineState.current));
    b.show(Timeline(items: _turns('b', 3), state: TimelineState.current));
    await app.pump(tester, at: chatAt(a.ref), look: look, settle: false);
    await rest();
    final names = steps.keys.toList();
    for (var i = 0; i < _steps; i++) {
      final name = names[chance.nextInt(names.length)];
      log.add(name);
      await steps[name]!();
      check();
    }
    // Everything ends, and so do the frames.
    for (final MapEntry(key: chat, value: text) in live.entries) {
      text.finish();
      chat.update(isRunning: false);
    }
    if (app.speech.isListening) {
      await said(() async => app.speech.listening!.finish());
    }
    if (app.recordings.now.value?.state == PlayState.playing) {
      await app.recordings.pause();
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 20),
    );
    expect(tester.binding.hasScheduledFrame, isFalse, reason: '$log');
    await tester.pumpWidget(const SizedBox());
  }
}

void main() {
  for (var seed = _first; seed < _first + _seeds; seed++) {
    for (final look in [
      const FcLook(
        DesignLanguage.material,
        reduceMotion: false,
        size: Size(412, 915),
        padding: EdgeInsets.only(top: 48, bottom: 24),
      ),
      const FcLook(
        DesignLanguage.cupertino,
        textScale: 1.6,
        reduceMotion: false,
        padding: EdgeInsets.only(top: 59, bottom: 34),
      ),
      const FcLook(
        DesignLanguage.glass,
        direction: TextDirection.rtl,
        reduceMotion: false,
        padding: EdgeInsets.only(top: 59, bottom: 34),
      ),
    ]) {
      testWidgets('nothing jumps, plays on or gets lost, ${look.name}, $seed', (
        tester,
      ) async {
        await _Walk(tester, TestApp()..fillWithSamples(), look, seed).run();
      });
    }
  }
}
