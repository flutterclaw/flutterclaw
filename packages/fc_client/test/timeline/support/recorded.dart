import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// A session of a real server: the events it sent, and the rows it stored.
final class Recorded {
  Recorded(this.name, this.rows, this.steps);

  final String name;
  final List<HermesMessage> rows;

  /// What happened, in order: events, and notes the user sent to the turn.
  final List<Object> steps;

  static List<Recorded> loadAll() {
    final folder = Directory('test/timeline/fixtures');
    final files = folder.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [for (final file in files) ...load(file)];
  }

  static Iterable<Recorded> load(File file) sync* {
    final json = asJsonMap(jsonDecode(file.readAsStringSync()))!;
    for (final session in json.objects('sessions')) {
      yield Recorded(
        session.str('session')!,
        [
          for (final row in session.objects('rows'))
            HermesMessage.fromJson(row),
        ],
        [
          for (final step in session.objects('events'))
            step.str('steer') ?? HermesFrame.decode(step)!,
        ],
      );
    }
  }
}
