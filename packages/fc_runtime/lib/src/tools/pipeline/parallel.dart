import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../../kernel/ports.dart';
import '../tool_traits.dart';

/// Whether [next] can run at the same time as [running] without one of them
/// seeing half of what the other does.
///
/// Reading tools join freely. Tools that write files join when all paths are
/// known and none contains another. Everything else runs alone, and so does
/// whatever might ask the user.
bool canRunTogether(ToolMatch next, List<ToolMatch> running, String workspace) {
  if (running.isEmpty) return true;
  if (!_isEligible(next) || !running.every(_isEligible)) return false;
  final nextAccess = _accessOf(next, workspace);
  return running.every(
    (other) => !_collide(nextAccess, _accessOf(other, workspace)),
  );
}

bool _isEligible(ToolMatch match) =>
    match.tool.isParallelSafeFor(match.arguments) &&
    switch (match.tool.riskOf(match.arguments)) {
      ToolRisk.read || ToolRisk.write => true,
      _ => false,
    };

/// The paths of a call, folded for comparison. A null list means anywhere.
typedef _Access = ({bool writes, List<String>? paths});

_Access _accessOf(ToolMatch match, String workspace) {
  final ToolMatch(:tool, :arguments) = match;
  final writes = tool.riskOf(arguments) == ToolRisk.write;
  final List<String>? paths;
  if (tool is NamesPaths) {
    paths = (tool as NamesPaths).pathsOf(arguments);
  } else if (tool.descriptor.pathArguments.isEmpty) {
    // A writer without paths changes something else than files, but two of them
    // may change the same thing.
    paths = writes ? null : const [];
  } else {
    paths = [
      for (final name in tool.descriptor.pathArguments)
        ...switch (pathsIn(arguments[name])) {
          // The tool decides, which may be the whole workspace.
          [] => const [''],
          final paths => paths,
        },
    ];
  }
  return (
    writes: writes,
    paths: paths == null
        ? null
        : [for (final path in paths) _fold(path, workspace)],
  );
}

/// Case is ignored, because the file system of the phone may ignore it too.
String _fold(String path, String workspace) =>
    p.posix.normalize(p.posix.join(workspace, path)).toLowerCase();

bool _collide(_Access a, _Access b) {
  if (!a.writes && !b.writes) return false;
  final left = a.paths;
  final right = b.paths;
  if (left == null) return right == null || right.isNotEmpty;
  if (right == null) return left.isNotEmpty;
  return left.any(
    (one) => right.any(
      (other) =>
          one == other ||
          p.posix.isWithin(one, other) ||
          p.posix.isWithin(other, one),
    ),
  );
}
