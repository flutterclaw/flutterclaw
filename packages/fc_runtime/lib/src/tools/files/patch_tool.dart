import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../policy/session_state.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'earlier_versions.dart';
import 'edit/v4a.dart';
import 'patch_transaction.dart';
import 'workspace_files.dart';

/// `patch`: find and replace in one file, or a V4A patch over several.
final class PatchTool extends Tool
    implements NamesPaths, LooksUpCalls, WritesStandingText, TicksOffTasks {
  PatchTool(this._kernel, this._states);

  final Kernel _kernel;
  final ToolSessionStates _states;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'patch',
    description:
        'Change parts of files; use this instead of sed or awk. Either replace '
        'old_string by new_string in path; small differences in white space '
        'are tolerated. Or send several changes at once in patch, all of which '
        'are made or none:\n*** Begin Patch\n*** Update File: path\n'
        '@@ a line above the change @@\n unchanged line\n-old line\n+new line\n'
        '*** Add File: path\n+content\n*** Delete File: path\n'
        '*** Move File: from -> to\n*** End Patch\nReturns a diff.',
    parameters: schema({
      'path': text('File to change.'),
      'old_string': text(
        'Text to replace. It must occur once, so include surrounding lines, '
        'unless replace_all is set.',
      ),
      'new_string': text('The new text; empty deletes.'),
      'replace_all': flag('Replace every occurrence.', fallback: false),
      'patch': text('A V4A patch, instead of the other arguments.'),
    }),
    toolset: 'files',
    risk: ToolRisk.write,
    isEager: true,
    isParallelSafe: true,
  );

  @override
  List<String>? pathsOf(JsonMap arguments) {
    final patch = arguments.text('patch');
    if (patch == null) return [arguments.str('path') ?? ''];
    try {
      return [
        for (final step in parseV4a(patch)) ...[
          step.path,
          if (step case MoveFile(:final destination)) destination,
          if (step case UpdateFile(:final moveTo?)) moveTo,
        ],
      ];
    } on PatchException {
      return null;
    }
  }

  @override
  ToolActionSummary describe(
    JsonMap arguments,
    Phrases say,
  ) => ToolActionSummary(
    action: [
      pathsOf(arguments)?.join(', ') ?? say('Several files'),
      if (arguments.text('patch') case final patch?)
        '\n${middleCut(patch, 4000, say: say)}'
      else ...[
        if (arguments.text('old_string') case final old?)
          '\n${say('Old text:')}\n${middleCut(old, 2000, say: say)}',
        if (arguments.text('new_string') case final replacement?)
          '\n${say('New text:')}\n${middleCut(replacement, 2000, say: say)}',
      ],
    ].join('\n'),
    explanation: say('Changes files in the workspace.'),
    scope: 'files',
    scopeLabel: say('writing files in the workspace'),
    facts: ActionFacts(path: pathsOf(arguments)?.join(', ')),
  );

  @override
  bool get looksUpScope => false;

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final own = describe(arguments, context.say);
    final ({String paths, String diff}) preview;
    try {
      preview = _plan(arguments, context).preview(context.say);
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
      return own;
    }
    return ToolActionSummary(
      action: own.action,
      explanation: own.explanation,
      scope: own.scope,
      scopeLabel: own.scopeLabel,
      facts: ActionFacts(path: preview.paths, diff: preview.diff),
    );
  }

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) =>
      WorkspaceFiles(context).areInstructions(pathsOf(arguments));

  @override
  bool onlyTicksOff(JsonMap arguments, ToolContext context) {
    try {
      return _plan(arguments, context).onlyTicksOff;
    } on ToolFailure {
      return false;
    }
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final transaction = _plan(arguments, context)..commit();
    return transaction.report(context);
  }

  /// Works out all changes without making any.
  PatchTransaction _plan(JsonMap arguments, ToolContext context) {
    final patch = arguments.text('patch');
    final path = arguments.text('path');
    final hasReplacement = arguments.text('old_string') != null;
    final files = WorkspaceFiles(context);
    final state = _states.of(context.sessionId);
    final transaction = PatchTransaction(
      files,
      state,
      EarlierVersions(_kernel, context, files, state.files),
      now: _kernel.now,
      callId: context.callId,
    );
    if (patch != null && !hasReplacement) {
      try {
        transaction.plan(parseV4a(patch));
      } on PatchException catch (error) {
        throw ToolFailure('${error.message}\nNo file was changed.');
      }
    } else if (path != null && patch == null) {
      transaction.replace(
        path,
        arguments.str('old_string') ?? '',
        arguments.str('new_string') ?? '',
        replaceAll: arguments.flag('replace_all'),
      );
    } else {
      throw const ToolFailure(
        'Send either path with old_string and new_string, or patch alone.',
      );
    }
    return transaction;
  }
}
