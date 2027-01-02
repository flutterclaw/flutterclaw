import 'dart:math';

import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../../engine/texts.dart';
import '../../kernel/kernel.dart';
import '../text_window.dart';
import '../tool_traits.dart';
import 'spill_store.dart';
import 'untrusted.dart';

/// Fits results into the model's context window and marks foreign text.
final class ResultShaper {
  ResultShaper(this._kernel);

  static const int maxChars = 100000;
  static const int maxMcpChars = 50000;
  static const int maxErrorChars = 2048;
  static const int previewChars = 1500;

  /// Results below this size are repeated rather than replaced by a stub.
  static const int _worthReplacing = 512;

  final Kernel _kernel;

  late final SpillStore spill = SpillStore(
    p.posix.join(_kernel.home, 'spill'),
    _kernel.clock,
  );

  /// Characters one result of an agent may have: 15 % of the context window,
  /// at four characters per token.
  int budgetFor(String agentId) {
    final agent = _kernel.agents.find(agentId);
    final model = agent == null ? null : _kernel.models.modelOf(agent);
    if (model == null) return maxChars;
    final window = _kernel.models.info(model).contextWindow;
    // Never more than a quarter of a small window.
    return (window * 4 * 0.15).floor().clamp(min(8000, window), maxChars);
  }

  /// Turns what [tool] returned into what the model reads.
  ToolResult shape(
    ToolResult result, {
    required Tool tool,
    required ToolContext context,
    required bool isUntrusted,
    required bool pagesItself,
    String? note,
    bool isRepetition = false,
  }) {
    var text = result.text;
    if (result.isError && tool is! FitsItsFailures) {
      text = middleCut(text, maxErrorChars);
    } else if (isRepetition && text.length >= _worthReplacing) {
      text =
          '[Same result as the previous identical call. It is not repeated '
          'here.]';
    } else if (!pagesItself) {
      final budget = min(
        budgetFor(context.agentId),
        tool.descriptor.toolset.startsWith('mcp-') ? maxMcpChars : maxChars,
      );
      if (text.length > budget) {
        text = _spilled(text, tool, context, isUntrusted: isUntrusted);
      }
    }
    if (isUntrusted && text.trim().isNotEmpty) {
      text = wrapUntrusted(text, source: tool.name);
    }
    if (result.quote.isNotEmpty) {
      text = '$text\n\n${wrapUntrusted(result.quote, source: tool.name)}';
    }
    if (text.isEmpty && result.media.isEmpty) text = '(no output)';
    // Outside of what is quoted, because these are our words.
    final notes = [if (result.isUnknown) ToolNote.unknown, ?note].join(' ');
    if (notes.isNotEmpty) text = '$text\n\n[Note: $notes]';
    return ToolResult(
      text: text,
      isError: result.isError,
      media: result.media,
      isForUser: result.isForUser,
      summary: result.summary,
      data: result.data,
      wasExecuted: result.wasExecuted,
      isUnknown: result.isUnknown,
    );
  }

  String _spilled(
    String text,
    Tool tool,
    ToolContext context, {
    required bool isUntrusted,
  }) {
    final sessionId = context.sessionId;
    if (sessionId == null) return middleCut(text, maxChars);
    final path = spill.save(
      text,
      sessionId: sessionId,
      name: context.callId ?? tool.name,
      isUntrusted: isUntrusted,
    );
    final head = safeHead(text, previewChars);
    final tail = safeTail(text, previewChars ~/ 3);
    return '<persisted-output>\n'
        'This tool result was too large (${text.length} characters).\n'
        'Full output saved to: $path\n'
        'Use the read_file tool with offset and limit to read specific parts of '
        'it. Do not request the same data again.'
        '${hasLongLines(text) ? ' Lines of more than $maxLineLength characters go on in the next one.' : ''}'
        '\n\n'
        'Preview (first ${head.length} characters):\n$head\n...\n'
        'End (last ${tail.length} characters):\n$tail\n'
        '</persisted-output>';
  }
}
