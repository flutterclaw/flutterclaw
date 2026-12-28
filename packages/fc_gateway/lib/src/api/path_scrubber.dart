import 'package:fc_runtime/fc_runtime.dart';

import '../path_spellings.dart';
import '../path_stream.dart';

/// Takes the directories of this phone out of what leaves it.
///
/// Tools speak of files by their absolute path. A client gets them relative to
/// the workspace, and every other directory of the app as `~`.
final class PathScrubber {
  const PathScrubber(this._runtime);

  final ClawRuntime _runtime;

  String text(String value) {
    if (!value.contains('/')) return value;
    var out = value;
    for (final (path, stand) in _places()) {
      out = out.replaceAll('$path/', stand.isEmpty ? '' : '$stand/');
      out = out.replaceAll(path, stand.isEmpty ? '.' : stand);
    }
    return out;
  }

  /// [text] for what arrives piece by piece. One for each text.
  PathStream stream() =>
      PathStream(text, paths: [for (final (path, _) in _places()) path]);

  /// [value], a JSON value, with every string in it cleaned.
  Object? json(Object? value) => switch (value) {
    final String string => text(string),
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) '$key': json(value),
    },
    final List<Object?> list => [for (final item in list) json(item)],
    _ => value,
  };

  /// Longest first, so that a workspace inside the home wins over the home.
  List<(String, String)> _places() {
    final directories = <(String, String)>[
      for (final agent in _runtime.agents.all) ...[
        (agent.workspace, ''),
        (agent.home, '~'),
      ],
      (_runtime.identity.home, '~'),
    ];
    final places = [
      for (final (path, stand) in directories)
        for (final spelling in spellingsOf(path))
          if (spelling.length > 1) (spelling, stand),
    ];
    return places..sort((a, b) => b.$1.length.compareTo(a.$1.length));
  }
}
