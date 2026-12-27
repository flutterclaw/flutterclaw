// Measures what the first frame of the app waits for: `dart run
// benchmark/first_frame.dart`, or compiled with `dart build cli` for numbers
// like those of the app.
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:path/path.dart' as p;

void main() {
  final directory = Directory.systemTemp.createTempSync('fc_first_frame');
  final path = p.join(directory.path, 'client.db');
  final files = KeptFiles(directory.path);
  ChatRef ref(int i) => ChatRef(machineId: 'm', agentId: 'a', chatId: '$i');
  try {
    final db = ClientDb.open(path);
    final memory = SqliteMemory(db, files: files)
      ..setFact('m', 'info', {'name': 'Studio', 'version': '1.0.6'})
      ..saveChats('m', [
        for (var i = 0; i < 1000; i++)
          ChatSummary(
            ref: ref(i),
            title: 'Chat number $i',
            preview: 'The beginning of the last message of this chat',
            lastActiveAt: DateTime.utc(2027).add(Duration(minutes: i)),
          ),
      ]);
    for (var i = 0; i < 50; i++) {
      memory.savePage(
        ref(i),
        RememberedPage(
          rows: [
            for (var row = 0; row < 200; row++)
              {'id': row, 'role': 'assistant', 'text': 'word ' * 480},
          ],
        ),
      );
    }
    final writing = Stopwatch()..start();
    memory.flush();
    stdout.writeln('write everything: ${writing.elapsedMilliseconds} ms');
    db.close();

    final openings = <int>[];
    final readings = <int>[];
    for (var round = 0; round < 60; round++) {
      final watch = Stopwatch()..start();
      final db = ClientDb.open(path);
      final memory = SqliteMemory(db, files: files);
      openings.add(watch.elapsedMicroseconds);
      watch.reset();
      memory
        ..fact('m', 'info')
        ..chats('m', const ChatFilter(), limit: 50);
      final page = memory.page(ref(round % 50))!;
      // What fits on a screen.
      page.rows.sublist(page.rows.length - 10);
      readings.add(watch.elapsedMicroseconds);
      memory.flush();
      db.close();
    }
    void report(String what, List<int> times) {
      times.sort();
      stdout.writeln(
        '$what: median ${times[times.length ~/ 2]} us, '
        'worst ${times.last} us',
      );
    }

    report('open the database', openings);
    report('read info, 50 chats and a page of 480 KB', readings);
  } finally {
    directory.deleteSync(recursive: true);
  }
}
