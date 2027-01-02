import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'message_rows.dart';
import 'session_rows.dart';

/// A conversation as a Markdown document for people.
String sessionMarkdown(
  SessionRecord session,
  Iterable<MessageRecord> messages, {
  String? model,
}) {
  final shown = messages.where(isShown).toList();
  final text = StringBuffer()
    ..writeln('# Session: ${session.title ?? session.id}')
    ..writeln('- Session ID: `${session.id}`')
    ..writeln('- Source: `${session.source}`');
  if (model != null) text.writeln('- Model: `$model`');
  if (session.title case final title?) text.writeln('- Title: $title');
  text
    ..writeln('- Started: ${_iso(session.startedAt)}')
    ..writeln('- Messages: ${shown.length}');
  for (final message in shown) {
    final content = messageText(message);
    final isTool = message.role == 'tool';
    if (!isTool && content.trim().isEmpty) continue;
    final who = switch (message.role) {
      'tool' => 'Tool: ${message.toolName ?? 'tool'}',
      '' => 'Message',
      final role => role[0].toUpperCase() + role.substring(1),
    };
    text
      ..writeln()
      ..writeln('## $who - ${_iso(message.at)}')
      ..writeln()
      ..writeln(isTool ? _folded(message, content) : content.trimRight());
  }
  return text.toString();
}

/// A tool result can be long, so it is closed until the reader opens it.
String _folded(MessageRecord message, String content) {
  // A fence longer than any in the text, or the text would end the block.
  final longest = RegExp('`{3,}')
      .allMatches(content)
      .fold(2, (most, run) => run[0]!.length > most ? run[0]!.length : most);
  final fence = '`' * (longest + 1);
  return '<details><summary>${message.toolName ?? 'tool'}</summary>\n\n'
      '${fence}text\n${content.trimRight()}\n$fence\n\n</details>';
}

/// A conversation as a JSON document for programs.
String sessionJson(
  ClawRuntime runtime,
  SessionRecord session,
  Iterable<MessageRecord> messages,
) => const JsonEncoder.withIndent('  ').convert({
  ...sessionRow(runtime, session),
  'messages': [
    for (final message in messages) messageRow(message, say: runtime.say),
  ],
});

String _iso(DateTime moment) {
  final utc = moment.toUtc();
  return DateTime.utc(
    utc.year,
    utc.month,
    utc.day,
    utc.hour,
    utc.minute,
    utc.second,
  ).toIso8601String().replaceFirst('.000Z', 'Z');
}

/// The name under which clients store the document.
String exportFilename(String sessionId, String format) {
  final safe = sessionId.replaceAll(RegExp('[^A-Za-z0-9_-]'), '');
  return 'hermes_session_${safe.isEmpty ? 'session' : safe}.$format';
}

/// The answer to `session.export`. [redact] removes what looks like a key.
JsonMap exportResult({
  required String sessionId,
  required String format,
  required String content,
  required bool redact,
}) => {
  'format': format,
  'filename': exportFilename(sessionId, format),
  'content': redact ? redactForSharing(content) : content,
};
