import 'package:fc_runtime/fc_runtime.dart';

import '../../path_stream.dart';
import '../rest/views/workspace_paths.dart';

/// Takes the directories of the phone out of what is sent.
///
/// Tools and commands speak of files by their absolute path. Clients see the
/// workspace of an agent as [VirtualWorkspace.root] and everything else of the
/// app below `/phone`.
final class PathVeil {
  PathVeil(this._runtime);

  final ClawRuntime _runtime;
  RegExp? _pattern;
  Map<String, String> _stands = const {};

  /// To be called when agents were added, moved or removed.
  void refresh() => _pattern = null;

  /// [json] may be encoded JSON or plain text.
  String call(String json) {
    final pattern = _pattern ??= _build();
    return json.replaceAllMapped(pattern, (match) => _stands[match[0]]!);
  }

  /// The same for what arrives piece by piece. One for each text.
  PathStream stream() {
    _pattern ??= _build();
    return PathStream(call, paths: [..._stands.keys]);
  }

  RegExp _build() {
    final stands = <String, String>{};
    void add(String path, String stand) {
      final clean = path.endsWith('/')
          ? path.substring(0, path.length - 1)
          : path;
      if (clean.length > 1) stands.putIfAbsent(clean, () => stand);
    }

    for (final agent in _runtime.agents.all) {
      add(agent.workspace, VirtualWorkspace.root);
      add(agent.home, '/phone');
    }
    add(_runtime.identity.home, '/phone');
    _stands = stands;
    // Longest first: a workspace inside the home is not `/phone/…`.
    final paths = stands.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (paths.isEmpty) return RegExp('(?!)');
    // The end of a name only: `/data/app` is not the start of `/data/app2`.
    return RegExp('(?:${paths.map(RegExp.escape).join('|')})(?![A-Za-z0-9_-])');
  }
}
