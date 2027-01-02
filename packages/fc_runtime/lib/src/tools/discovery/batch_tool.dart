import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/tool.dart';
import '../../kernel/ports.dart';

/// Several calls in one `tool_call`. It only exists while they run; the
/// executor handles each of [matches] like a call of its own.
final class BatchTool extends Tool {
  BatchTool(this.descriptor, this.matches);

  static const int maxCalls = 10;

  @override
  final ToolDescriptor descriptor;
  final List<ToolMatch> matches;

  @override
  ToolRisk riskOf(JsonMap arguments) => matches
      .map((match) => match.tool.riskOf(match.arguments))
      .reduce((a, b) => a.index > b.index ? a : b);

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          for (final match in matches)
            match.tool.describe(match.arguments, say).action,
        ].join('\n'),
        explanation: say('Runs several tools.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) =>
      throw StateError('The calls of a batch are run one by one');

  /// One result with those of all calls, in the order of [matches].
  ToolResult combine(List<ToolResult> results, Phrases say) => ToolResult(
    text: [
      for (final (index, result) in results.indexed)
        '[${index + 1}/${results.length}] ${matches[index].tool.name}'
            '${result.isError ? ' (failed)' : ''}\n${result.text}',
    ].join('\n\n'),
    isError: results.every((result) => result.isError),
    media: <MediaPart>[for (final result in results) ...result.media],
    summary: say('Tools: {count}', {'count': results.length}),
    wasExecuted: results.any((result) => result.wasExecuted),
    isUnknown: results.any((result) => result.isUnknown),
  );
}
