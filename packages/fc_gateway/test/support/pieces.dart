import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/testing.dart';

/// Thinks [reasoning] and says [text] three characters at a time, so that a
/// path in them is split over many pieces. The first piece of each has [first]
/// characters: what comes after it may be joined before it is sent.
ScriptedReply inPieces(
  String text, {
  required String reasoning,
  int first = 3,
}) => (request) async* {
  yield LlmStarted(request.models.first);
  for (final piece in _pieces(reasoning, first)) {
    yield ReasoningDelta(piece);
  }
  for (final piece in _pieces(text, first)) {
    yield TextDelta(piece);
  }
  yield LlmCompleted(
    message: LlmMessage.assistant(text),
    finish: LlmFinish.stop,
    usage: const LlmUsage(input: 10, output: 5, calls: 1),
    model: request.models.first,
    reasoning: reasoning,
  );
};

Iterable<String> _pieces(String text, int first) sync* {
  var at = 0;
  var end = first;
  while (at < text.length) {
    yield text.substring(at, end < text.length ? end : text.length);
    at = end;
    end += 3;
  }
}
