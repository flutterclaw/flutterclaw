import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'realistic_home.dart';
import 'support.dart';

/// In place of a value.
final List<Object?> _odd = [
  null, true, 0, -1, 1e308, 9007199254740993, -9223372036854775808, //
  '', '%E9', '\u0000', '\uD800', '\u202Eabc', 'a' * 70000, '../../x', 'C:\\x',
  '9999999-01-01T00:00:00Z', '99 99 * * *', ':', 'cron:', r'{"$ref":5}',
  <Object?>[], <String, Object?>{}, <Object?>[null, 1, <Object?>[]],
  'data:image/png;base64,%%%', 'http://[::1', 'https://a.test:99999999/',
];

/// Into the middle of a text.
const List<String> _pieces = [
  'https://a.test/caf%E9', 'https://a.test/a%zzb?x=%', 'https://%E9.test/', //
  'https://a.test/?q=%F1o&to=https%3A%2F%2Fb.test%2F%E9', 'http://[::1/x',
  'https://user:p%ss@a.test/', 'http://192.168.1.1:99999999/', 'xn--', '%',
  'ana%E9@x.test', '+54 9 11 5555 1234', '120363041234567890@g.us', '\uDC00',
  'https://a.test/{a,b}[1-3]', '```\nhttps://a.test/%E9\n```', '\\u0000',
];

/// Every value of [json] with what holds it.
Iterable<(Object, Object)> _placesIn(Object? json) sync* {
  final entries = switch (json) {
    final Map<Object?, Object?> map => map.entries,
    final List<Object?> list => list.asMap().entries,
    _ => const <MapEntry<Object?, Object?>>[],
  };
  for (final MapEntry(:key, :value) in entries) {
    yield (json!, key!);
    yield* _placesIn(value);
  }
}

/// [text], which is JSON, with something odd in it.
String _damaged(String text, Random random) {
  final json = jsonDecode(text);
  final places = _placesIn(json).toList();
  if (places.isEmpty) return text;
  // What a tool was called with is JSON inside of a text.
  final calls = places.where((place) => place.$2 == 'arguments').toList();
  final (holder, key) = calls.isNotEmpty && random.nextInt(3) > 0
      ? calls[random.nextInt(calls.length)]
      : places[random.nextInt(places.length)];
  void put(Object? value) => switch (holder) {
    final Map<Object?, Object?> map => map[key] = value,
    final List<Object?> list => list[key as int] = value,
    _ => null,
  };
  final old = switch (holder) {
    final Map<Object?, Object?> map => map[key],
    final List<Object?> list => list[key as int],
    _ => null,
  };
  if (key == 'arguments' && old is String && old.startsWith('{')) {
    put(_damaged(old, random));
  } else if (old is String && random.nextBool()) {
    final at = random.nextInt(old.length + 1);
    final piece = _pieces[random.nextInt(_pieces.length)];
    put('${old.substring(0, at)}$piece${old.substring(at)}');
  } else if (holder is Map && random.nextInt(5) == 0) {
    holder.remove(key);
  } else {
    put(_odd[random.nextInt(_odd.length)]);
  }
  return jsonEncode(json);
}

void _damage(File file, Random random) {
  final lines = file.path.endsWith('.jsonl')
      ? file.readAsLinesSync()
      : [file.readAsStringSync()];
  final at = random.nextInt(lines.length);
  try {
    lines[at] = _damaged(lines[at], random);
  } on FormatException {
    // Another round has broken what is inside.
    return;
  }
  file.writeAsStringSync(lines.join('\n'));
}

/// Adds a routine that opens pages. Returns the file with its conversation.
File _addBusyRoutine(LegacyHome home) {
  const task = 'Read https://news.test/today and mail it to ana@x.test';
  final file = File(p.join(home.path, 'agents/$luna/cron/jobs.json'));
  final jobs = jsonDecode(file.readAsStringSync()) as List<Object?>;
  jobs.add({...jobs.first! as JsonMap, 'id': 'busy', 'task': task});
  file.writeAsStringSync(jsonEncode(jobs));
  final chat = home.transcript('cron:busy', at: DateTime.utc(2026, 12, 20, 9))
    ..user('Scheduled task: $task')
    ..call('a', 'web_fetch', {
      'url': 'https://news.test/today?to=https%3A%2F%2Fother.test%2Fx',
    }, 'See https://news.test/more')
    ..call('b', 'http_request', {
      'url': 'https://api.test/v1',
      'body': '{"to":"https://hook.test/x"}',
    }, 'ok')
    ..call('c', 'web_browse', {'url': 'https://shop.test/offers'}, 'Offers')
    ..assistant('Done');
  return File(chat.path);
}

void main() {
  test('odd data never keeps the phone from moving in', () async {
    for (var seed = 0; seed < 120; seed++) {
      final random = Random(seed);
      final phone = UpdatedPhone();
      writeRealisticHome(phone.legacy);
      final busy = _addBusyRoutine(phone.legacy);
      final files = [
        for (final entry in phone.legacy.directory.listSync(recursive: true))
          if (entry is File && entry.path.contains('.json')) entry,
      ]..sort((a, b) => a.path.compareTo(b.path));
      for (var i = 0; i < 8; i++) {
        _damage(i.isEven ? busy : files[random.nextInt(files.length)], random);
      }
      await expectLater(
        phone.migrate(),
        completion(isNotNull),
        reason: '$seed',
      );
      final runtime = await phone.open();
      for (final session in sessionsOf(runtime)) {
        transcriptOf(runtime, session.id);
      }
      await runtime.close(grace: Duration.zero);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
