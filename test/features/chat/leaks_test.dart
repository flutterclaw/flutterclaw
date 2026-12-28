import 'dart:developer' show reachabilityBarrier;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/chat_page.dart';
import 'package:flutterclaw/features/chat/views/conversation.dart';

import '../../support/heavy_world.dart';
import 'support.dart';

/// Nothing of a chat stays in memory once its page is gone.
void main() {
  final seen = <String, WeakReference<Object>>{};

  List<String> left() => [
    for (final MapEntry(key: name, value: one) in seen.entries)
      if (one.target != null) name,
  ];

  void note(WidgetTester tester, String when, LiveText live) {
    void keep(String name, Object it) =>
        seen['$name $when'] = WeakReference(it);
    keep('page', tester.state(find.byType(ChatPage)));
    keep('conversation', tester.element(find.byType(Conversation)));
    keep('transcript', tester.state(find.byType(FcTranscript)));
    keep('composer', tester.state(find.byType(FcComposer)));
    keep('text', live);
  }

  /// Opens a chat, lets half an answer arrive and leaves.
  Future<void> visit(WidgetTester tester, TestApp app, int round) async {
    final chat = app.addLongChat(60, 'visit $round');
    app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
    await tester.play(const Duration(seconds: 1));
    final live = LiveText();
    chat
      ..update(isRunning: true, runningSince: tester.binding.clock.now())
      ..add(AgentReply(id: 'live', live: live));
    for (var i = 0; i < 20; i++) {
      live.add('and on, **line $i**\n');
      await tester.pump(const Duration(milliseconds: 40));
    }
    note(tester, 'of visit $round', live);
    app.navigator.go(Destination.chats, []);
    await tester.play(const Duration(seconds: 1));
    // The machine forgets it, and what is left is what the screens hold.
    chat.update(isRunning: false);
    app.machine.allChats.remove(chat);
  }

  testWidgets('chats that were closed are gone', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester);
    for (var round = 0; round < 3; round++) {
      await visit(tester, app, round);
    }
    // The clock of the last picture and the focus let go with the next page.
    app.navigator.go(Destination.routines);
    await tester.play(const Duration(seconds: 1));
    expect(seen, hasLength(15));
    // The test itself lets go of the last picture when the first one returns.
    // How soon the old part of memory is looked at depends on the computer, so
    // it is asked again while something is left. What is held stays for good.
    for (var tries = 0; tries < 30; tries++) {
      await tester.runAsync(_collect);
      if (tries > 0 && left().isEmpty) break;
    }
    expect(left(), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}

/// Returns when memory was looked at a few times. Many small objects, because
/// large ones do not make the young part of it be collected, and what is dead in
/// there still holds what is old. Large ones too, which are born old: enough of
/// them make the old part be collected.
Future<void> _collect() async {
  final now = reachabilityBarrier;
  var kept = <Object>[];
  final large = <List<int>>[];
  while (reachabilityBarrier < now + 3) {
    for (var i = 0; i < 100000; i++) {
      kept.add([Object()]);
    }
    if (kept.length > 3000000) kept = [];
    large.add(List.filled(100000, 0));
    if (large.length > 100) large.removeAt(0);
    await Future<void>.delayed(Duration.zero);
  }
}
