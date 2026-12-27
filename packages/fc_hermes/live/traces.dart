import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'support/lab.dart';

/// Decodes everything the lab has ever recorded, and makes the small samples
/// in `test/fixtures` from it.
///
/// Run with `dart run live/traces.dart [decode|fixtures]`.
Future<void> main(List<String> arguments) => runScenarios(
  arguments.isEmpty ? const ['decode'] : arguments,
  {'decode': _decode, 'fixtures': _fixtures},
);

Iterable<(String file, JsonMap frame)> _received() sync* {
  final files = [
    for (final entry in Directory(
      '${Lab.folder}/traces',
    ).listSync(recursive: true))
      if (entry is File && entry.path.endsWith('.jsonl')) entry,
  ]..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    for (final line in file.readAsLinesSync()) {
      final record = tryDecodeJsonObject(line);
      if (record?.str('dir') != 's2c') continue;
      final frame = record!.object('frame');
      if (frame != null) yield (file.path, frame);
    }
  }
}

/// Every event in [frame], live or replayed.
Iterable<JsonMap> _eventsIn(JsonMap frame) sync* {
  if (frame.str('method') == 'event') {
    if (frame.object('params') case final JsonMap event) yield event;
  }
  final result = frame.object('result');
  if (result == null) return;
  yield* result.objects('events').where((item) => item.str('type') != null);
  for (final window in result.objects('per_session_replay')) {
    yield* window.objects('events');
  }
}

Future<void> _decode() async {
  final counts = <String, int>{};
  final unknown = <String>{};
  for (final (file, frame) in _received()) {
    for (final event in _eventsIn(frame)) {
      final decoded = HermesFrame.decode(event);
      if (decoded == null) throw StateError('No event in $file');
      counts.update(decoded.type, (n) => n + 1, ifAbsent: () => 1);
      if (decoded.event is UnknownEvent) unknown.add(decoded.type);
    }
  }
  final total = counts.values.fold(0, (a, b) => a + b);
  stdout.writeln('      $total events of ${counts.length} types');
  expect(unknown.isEmpty, 'Not decoded: $unknown');
}

Future<void> _fixtures() async {
  final folder = Directory('test/fixtures')..createSync(recursive: true);
  _writeEvents(File('${folder.path}/events.jsonl'));
  _writeSchemas(File('${folder.path}/schemas.json'));
}

/// One sample for each set of fields an event was seen with.
void _writeEvents(File file) {
  final seen = <String>{};
  final lines = <String>[];
  for (final (_, frame) in _received()) {
    for (final event in _eventsIn(frame)) {
      final payload = event.object('payload') ?? const {};
      final shape =
          '${event.str('type')} '
          '${(payload.keys.toList()..sort()).join(',')}';
      if (seen.add(shape)) lines.add(jsonEncode(_shortened(event)));
    }
  }
  file.writeAsStringSync('${lines.join('\n')}\n');
}

/// Cuts long texts and lists, which prove nothing more.
Object? _shortened(Object? value, [int depth = 0]) => switch (value) {
  final String text when text.length > 120 => text.substring(0, 120),
  final List<Object?> items => [
    for (final item in items.take(3)) _shortened(item, depth + 1),
  ],
  final Map<Object?, Object?> fields => {
    for (final entry in fields.entries.take(depth > 2 ? 8 : 60))
      '${entry.key}': _shortened(entry.value, depth + 1),
  },
  _ => value,
};

/// The published rules for the methods this package calls, without the texts.
void _writeSchemas(File file) {
  final all = tryDecodeJsonObject(
    File('${Lab.folder}/schemas.json').readAsStringSync(),
  )!;
  final source = [
    for (final entry in Directory('lib').listSync(recursive: true))
      if (entry is File) entry.readAsStringSync(),
  ].join();
  JsonMap pick(String group, List<String> parts) => {
    for (final MapEntry(:key, :value) in all.object(group)!.entries)
      if (source.contains("'$key'"))
        key: {for (final part in parts) part: _bare(asJsonMap(value)?[part])},
  };
  file.writeAsStringSync(
    jsonEncode({
      'canonical': pick('CANONICAL_METHODS', ['params', 'result']),
      'legacy': pick('METHODS', ['params', 'result']),
      'server_requests': pick('SERVER_REQUESTS', ['params', 'result']),
      'events': pick('EVENTS', ['payload']),
    }),
  );
}

/// Removes documentation. A field can be called `title` too, so only the ones
/// next to a rule go.
Object? _bare(Object? value, {bool isFieldList = false}) => switch (value) {
  final List<Object?> items => [for (final item in items) _bare(item)],
  final Map<Object?, Object?> fields => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (isFieldList ||
          !const {'title', 'description', 'default'}.contains(key))
        '$key': _bare(
          value,
          isFieldList: !isFieldList && (key == 'properties' || key == r'$defs'),
        ),
  },
  _ => value,
};
