import '../kernel/kernel.dart';

/// Tells the tools which results the model still reads in [sessionId], after
/// some were shortened or went away. What they remember of others would keep it
/// from ever reading them again.
void tellToolsOfHistory(Kernel kernel, String sessionId) =>
    kernel.toolBox.historyShortened(
      sessionId,
      whole: {
        for (final row in kernel.store.messages.history(sessionId))
          // The text for the model is only there when it was shortened.
          if (row.message.role == 'tool' && row.apiText == null)
            ?row.message.toolCallId,
      },
    );
