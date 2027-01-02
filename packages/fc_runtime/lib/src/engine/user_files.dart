import 'package:fc_llm/fc_llm.dart';

import '../api/session.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';

/// Tools whose media are made for the user rather than for the model.
const Set<String> _makers = {'image_generate', 'text_to_speech'};

/// Whether the media of [result] go to the user with the answer of the turn.
bool isForUser(String toolName, ToolResult result) =>
    !result.isError && (result.isForUser || _makers.contains(toolName));

/// The files that went to the user with the answer of [turn], the stored
/// messages of a turn that is over.
List<MediaPart> filesForUser(List<MessageRecord> turn) => [
  ...?turn.where((message) => message.role == 'assistant').lastOrNull?.media,
  for (final message in turn)
    if (message.role == 'tool' &&
        !message.isError &&
        // The only other tool that hands files over.
        (message.toolName == 'send_message' ||
            _makers.contains(message.toolName)))
      ...message.media,
];

/// What the model hears about files of its answer when a program asked over the
/// API, which gets words: it must not promise more than arrives there. Null
/// for everybody who gets the files.
String? filesForProgram(Kernel kernel, ToolContext context) {
  final session = context.sessionId;
  return session != null &&
          kernel.store.sessions.find(session)?.source == SessionSource.api
      ? 'The program that asked gets small pictures with your answer. Of any '
            'other file it gets only the name: the file stays in this chat on '
            'the phone. Do not write where files are stored.'
      : null;
}
