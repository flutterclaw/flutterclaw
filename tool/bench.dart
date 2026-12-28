// Measures what the screens cost in what people do most. Run it on a phone with
//
//     flutter run --profile --flavor full -t tool/bench.dart
//
// or without `--flavor full` on an iPhone. It takes the place of the app, so do
// not run it on a phone whose chats you want to keep. See
// docs/architecture/performance.md.
//
// Machines, chats and answers are the ones of the tests, so it needs no network.
// It prints a line for each scenario, and then all of them as a table. The binding
// is that of the app. The one of a test asks for a picture after each picture.

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/app.dart';

import '../test/support/app_harness.dart';
import '../test/support/heavy_world.dart';
import 'bench/meter.dart';

/// Scenarios whose name does not contain this are left out.
const _only = String.fromEnvironment('ONLY');

Future<void> main() async {
  final hand = LiveWidgetController(WidgetsFlutterBinding.ensureInitialized());
  final meter = Meter();
  final scenarios = _Scenarios(hand, meter);
  await _wait(seconds: 1);
  for (final MapEntry(key: name, value: run) in scenarios.all.entries) {
    if (!name.contains(_only)) continue;
    await run();
    runApp(const SizedBox());
    await _wait(milliseconds: 300);
  }
  meter.tell();
}

final class _Scenarios {
  _Scenarios(this._hand, this._meter);

  /// Of the user.
  final WidgetController _hand;
  final Meter _meter;
  late TestApp _app;

  late final Map<String, Future<void> Function()> all = {
    'list': _list,
    'chat': _chat,
    for (final pieces in const [5, 50, 200])
      'answer $pieces': () => _answer(pieces),
    'answer further up': () => _answer(50, isReadingAbove: true),
    'step': _step,
    'typing': _typing,
    'visits': _visits,
  };

  TestApp _newApp() => _app = TestApp()
    ..fillWithSamples()
    ..addManyChats();

  Future<void> _show(Place place) async {
    _app.navigator = createNavigator(place);
    runApp(FlutterClawApp(services: _app.services, navigator: _app.navigator));
    await _wait(milliseconds: 600);
  }

  Future<void> _showChat(FakeChat chat) => _show(
    Place(
      trails: {
        Destination.chats: [ChatSpot(chat.ref)],
      },
    ),
  );

  Future<void> _list() async {
    final chat = _newApp().chatNamed('Trip to Lisbon');
    // The orb of an agent at work moves, and here the list is measured.
    for (final machine in _app.fleet.machines.value.cast<FakeMachine>()) {
      for (final chat in machine.allChats) {
        chat.update(isRunning: false);
      }
    }
    // Not the list at once: Flutter does not tell what the first page has cost.
    await _show(const Place(destination: Destination.routines));
    await _meter.of('the list of 500 chats opens', () async {
      _app.navigator.go(Destination.chats);
      await _wait(seconds: 1);
    });
    final list = find.byType(Scrollable).first;
    await _meter.of('it is scrolled', () async {
      for (var i = 0; i < 4; i++) {
        await _hand.fling(list, const Offset(0, -500), 3000);
        await _wait(milliseconds: 700);
      }
      await _hand.fling(list, const Offset(0, 900), 9000);
      await _wait(milliseconds: 1500);
    });
    await _meter.of('one chat changes ten times a second', () async {
      for (var i = 0; i < 50; i++) {
        chat.update(title: 'Trip to Lisbon $i');
        await _wait(milliseconds: 100);
      }
    });
    await _meter.of('nothing happens in the list', () => _wait(seconds: 5));
  }

  Future<void> _chat() async {
    final chat = _newApp().addLongChat();
    await _show(const Place());
    await _meter.of('a chat of 2,000 messages opens', () async {
      _app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
      await _wait(seconds: 1);
    });
    final transcript = find.byType(FcTranscript);
    await _meter.of('it is scrolled up and down', () async {
      for (final way in const [1, 1, 1, 1, -1, -1, -1, -1]) {
        await _hand.fling(transcript, Offset(0, way * 400), 3000);
        await _wait(milliseconds: 700);
      }
    });
    // Until it has come to rest.
    await _wait(seconds: 2);
    await _meter.of('nothing happens in the chat', () => _wait(seconds: 5));
  }

  /// Goes from the list into long chats and back. What stays in memory grows with
  /// the first of them and not with those that follow.
  Future<void> _visits() async {
    final app = _newApp();
    final chats = [
      for (var i = 0; i < 50; i++) app.addLongChat(200, 'visit $i'),
    ];
    await _show(const Place());
    for (final (index, some) in [
      for (var i = 0; i < 50; i += 10) chats.sublist(i, i + 10),
    ].indexed) {
      await _meter.of('ten chats open and close, round ${index + 1}', () async {
        for (final chat in some) {
          _app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
          await _wait(milliseconds: 500);
          _app.navigator.go(Destination.chats, []);
          await _wait(milliseconds: 500);
        }
      });
    }
  }

  /// The answer arrives in [pieces] pieces a second.
  Future<void> _answer(int pieces, {bool isReadingAbove = false}) async {
    final chat = _newApp().addLongChat(200);
    await _showChat(chat);
    if (isReadingAbove) {
      await _hand.fling(find.byType(FcTranscript), const Offset(0, 600), 3000);
      await _wait(milliseconds: 1500);
    }
    final live = LiveText();
    chat
      ..add(const UserMessage(id: 'why', text: 'Why is the list slow?'))
      ..update(isRunning: true, runningSince: DateTime.now())
      ..add(AgentReply(id: 'live', live: live));
    await _wait(milliseconds: 600);
    final waiting = piecesOf(longAnswer * 5).iterator;
    final where = isReadingAbove ? ', read further up' : '';
    await _meter.of('an answer, $pieces pieces a second$where', () async {
      final clock = Stopwatch()..start();
      var sent = 0;
      while (clock.elapsed < const Duration(seconds: 10)) {
        final due = clock.elapsedMilliseconds * pieces ~/ 1000;
        for (; sent < due && waiting.moveNext(); sent++) {
          live.add(waiting.current);
        }
        await _wait(milliseconds: 1000 ~/ pieces);
      }
    });
    live.finish();
    chat.update(isRunning: false);
    await _wait(milliseconds: 600);
  }

  Future<void> _step() async {
    final chat = _newApp().addLongChat(200);
    await _showChat(chat);
    chat
      ..update(isRunning: true, runningSince: DateTime.now())
      ..add(
        Work(
          id: 'work',
          isRunning: true,
          at: DateTime.now(),
          entries: [
            ToolStep(
              id: 'step',
              tool: 'web_search',
              state: StepState.running,
              startedAt: DateTime.now(),
            ),
          ],
        ),
      );
    await _wait(milliseconds: 600);
    await _meter.of('a step takes its time', () => _wait(seconds: 10));
    chat.update(isRunning: false);
  }

  Future<void> _typing() async {
    await _showChat(_newApp().addLongChat(200));
    final field = find.byType(EditableText).last;
    // As the keyboard of the system does it.
    void write(String text) => _hand
        .state<EditableTextState>(field)
        .updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );
    Future<void> type(String before) async {
      for (var i = 0; i < 50; i++) {
        write('$before${'and so on '.substring(0, i % 10)}');
        await _wait(milliseconds: 100);
      }
    }

    await _hand.tap(field);
    await _wait(milliseconds: 600);
    await _meter.of('ten letters a second', () => type('Hello '));
    final much = 'A long line about the garden. ' * 340;
    write(much);
    await _wait(milliseconds: 600);
    await _meter.of('the same below 10 KB', () => type(much));
  }
}

Future<void> _wait({int seconds = 0, int milliseconds = 0}) =>
    Future.delayed(Duration(seconds: seconds, milliseconds: milliseconds));
