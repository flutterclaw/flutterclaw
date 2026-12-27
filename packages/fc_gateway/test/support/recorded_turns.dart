import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import 'hermes_lab.dart';

/// One event of a turn, without its values.
typedef Beat = ({String name, Set<String> keys, Set<String> envelope});

/// Turns recorded from a Hermes server: the order of the events and the names
/// of their fields. Status words, joined text and news about other sessions are
/// left out, because their number depends on the moment.
Map<String, List<Beat>> recordedTurns() {
  final json = jsonDecode(
    File('test/hermes/fixtures/recorded_turns.json').readAsStringSync(),
  ) as JsonMap;
  return {
    for (final name in json.keys)
      name: [
        for (final row in json.objects(name))
          (
            name: _named(row.str('type')!, row.str('kind')),
            keys: {...row.list('keys').cast<String>()},
            envelope: {...row.list('envelope').cast<String>()},
          ),
      ],
  };
}

String _named(String type, String? kind) => kind == null ? type : '$type:$kind';

const Set<String> _aside = {
  'thinking.delta',
  'sessions.changed',
  'session.title',
  'gateway.ready',
};

/// The frames of [client] in the form of a recording.
List<Beat> beatsOf(Talk client) {
  final beats = <Beat>[];
  for (final frame in client.frames) {
    final method = frame['method'];
    if (method == null) continue;
    if (method != 'event') {
      beats.add((
        name: 'request $method',
        keys: {...frame.object('params')!.keys},
        envelope: const {},
      ));
      continue;
    }
    final event = EventFrame(frame.object('params')!);
    if (_aside.contains(event.type)) continue;
    final isState = event.payload.containsKey('pending');
    final beat = (
      name: event.type == 'session.info'
          ? 'session.info:${isState ? 'state' : 'settings'}'
          : event.type,
      keys: {...event.payload.keys},
      envelope: {...event.params.keys},
    );
    final isRepeated =
        beats.lastOrNull?.name == beat.name &&
        (beat.name.endsWith('.delta') || beat.name.endsWith(':settings'));
    if (!isRepeated) beats.add(beat);
  }
  return beats;
}
