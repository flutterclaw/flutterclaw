import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../files/workspace_files.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';

/// What the arguments stand for, in the spelling rules are written in: paths
/// relative to the workspace and without links, addresses in full, chats by
/// address and by name.
ArgumentNames argumentNames(Tool tool, JsonMap arguments, ToolContext context) {
  final files = WorkspaceFiles(context);
  List<String> namesOfPath(String path) {
    try {
      return [files.relative(files.resolve(path))];
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
      return const [];
    }
  }

  return {
    for (final name in tool.descriptor.pathArguments)
      if (pathsIn(arguments[name]) case final paths when paths.isNotEmpty)
        name: [for (final path in paths) namesOfPath(path)],
    if (tool is NamesPaths)
      'path': [
        for (final path
            in (tool as NamesPaths).pathsOf(arguments) ?? const <String>[])
          namesOfPath(path),
      ],
    if (tool is NamesTargets) ...(tool as NamesTargets).namesIn(arguments),
  };
}
