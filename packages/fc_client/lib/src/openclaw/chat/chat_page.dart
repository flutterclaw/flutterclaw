import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/timeline.dart';
import '../../ports/memory.dart';
import 'chat_log.dart';
import 'row_codec.dart';

/// How many entries of a chat are remembered.
const rememberedRows = 50;

/// The end of the conversation in [log], to be remembered.
RememberedPage pageOf(ChatLog log, {String? title, String? model}) {
  final rows = log.rows;
  return RememberedPage(
    rows: [
      for (final row in rows.skip(
        rows.length > rememberedRows ? rows.length - rememberedRows : 0,
      ))
        rowOf(row),
    ],
    facts: withoutNulls({
      'sessionId': log.sessionId,
      'title': title,
      'model': model,
      'failures': log.failures.isEmpty
          ? null
          : {
              for (final MapEntry(:key, :value) in log.failures.entries)
                key: withoutNulls({
                  'id': value.id,
                  'kind': value.kind.name,
                  'detail': value.detail,
                  'provider': value.provider,
                  'model': value.model,
                  'canRetry': value.canRetry,
                }),
            },
    }),
  );
}

/// Puts what was remembered into [log].
void restorePage(ChatLog log, RememberedPage page) {
  final failures = page.facts.object('failures') ?? const {};
  for (final MapEntry(:key, :value) in failures.entries) {
    final json = asJsonMap(value);
    final id = json?.text('id');
    if (json == null || id == null) continue;
    log.failures[key] = ChatFailure(
      id: id,
      kind:
          FailureKind.values.asNameMap()[json.str('kind')] ?? FailureKind.other,
      detail: json.text('detail'),
      provider: json.text('provider'),
      model: json.text('model'),
      canRetry: json.flag('canRetry', orElse: true),
    );
  }
  log.load(
    ChatHistory(
      messages: [for (final row in page.rows) ChatMessage.fromJson(row)],
      sessionId: page.facts.text('sessionId'),
    ),
  );
}
