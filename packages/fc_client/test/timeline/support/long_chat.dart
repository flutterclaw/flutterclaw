import 'dart:math';

import 'package:fc_hermes/fc_hermes.dart';

import 'server.dart';

/// Messages in [longChat], each with one tool and one reply.
const int longChatMessages = 1250;

/// A chat of 5,000 rows, shown page by page as somebody does who scrolls back
/// to its beginning.
Server longChat() {
  final server = Server(isPhone: true);
  for (var i = 0; i < longChatMessages; i++) {
    server
      ..userRow('Message $i', id: 'message-$i')
      ..agentRow('Let me look at $i.', calls: ['old$i'])
      ..resultRow('old$i', text: 'What there is about $i. ' * 8)
      ..agentRow('That is all about $i. ' * 12);
  }
  const page = 100;
  final rows = server.rows;
  server.load(from: rows.last.rowId! - page + 1);
  while (server.book.stretches.firstRow! > 101) {
    final end = server.book.stretches.firstRow! - 101;
    final start = max(0, end - page);
    server.book.showOlder(rows.sublist(start, end), isStart: start == 0);
  }
  return server;
}

/// The events of one long turn: about 2,000 pieces of thoughts and texts, and
/// ten tools. They are not shown yet.
List<HermesFrame> longTurn(Server server) {
  server
    ..isConnected = false
    ..start(id: 'last', text: 'Do it');
  for (var step = 0; step < 10; step++) {
    server.step(step + 1);
    for (var i = 0; i < 60; i++) {
      server.event('reasoning.delta', {'text': 'a thought '});
    }
    for (var i = 0; i < 130; i++) {
      server.say('word $i ', segment: step);
    }
    server.tool('new$step');
  }
  server
    ..step(11)
    ..say('That is all.', segment: 10)
    ..end('That is all.')
    ..isConnected = true;
  return server.events;
}
