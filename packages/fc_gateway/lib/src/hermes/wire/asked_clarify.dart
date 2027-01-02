import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/open_prompt_rows.dart';
import 'viewer.dart';

/// Questions of an agent that are open at the clients, with the answers given
/// so far.
final class AskedClarify {
  AskedClarify(this.prompt, {required this.isRequest});

  /// As the runtime has it now: its time begins anew with each answer.
  ClarifyPrompt prompt;

  /// Whether it went out as a request of the server.
  final bool isRequest;

  /// The question some client got as a row or an event, and which it must be
  /// told to take away. Null when all got the request.
  ClarifyQuestion? shown;
  final String requestId = 'srq-${randomHex(6)}';

  /// By question id. Empty when the user skipped the question.
  final Map<String, String> answers = {};
  final Set<Viewer> declined = {};

  Iterable<ClarifyQuestion> get unanswered =>
      prompt.questions.where((question) => !answers.containsKey(question.id));

  ClarifyQuestion? get current => unanswered.firstOrNull;

  /// Hermes has one prompt id per question.
  String idOf(ClarifyQuestion question) =>
      prompt.questions.length == 1 ? prompt.id : '${prompt.id}-${question.id}';

  ClarifyQuestion? questionOf(String promptId) => prompt.questions
      .where((question) => idOf(question) == promptId)
      .firstOrNull;

  /// The question to answer next, as a row.
  JsonMap show({DateTime? now}) {
    final question = shown = current!;
    return clarifyRow(prompt, question, promptId: idOf(question), now: now);
  }

  JsonMap openRequest(String sessionId) => {
    'id': requestId,
    'method': 'clarify',
    'params': {
      ...clarifyRequestParams(prompt, locked: answers),
      'session_id': sessionId,
    },
  };

  JsonMap request({required String sessionId}) => {
    'jsonrpc': '2.0',
    ...openRequest(sessionId),
  };
}
