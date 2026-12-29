import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../killable_work.dart';
import '../tool_failure.dart';
import '../web/html_text.dart';

/// A message with its text in a form a model reads.
typedef ReadableMail = ({MailMessage message, String text});

/// Takes [source] apart, in an isolate that can be stopped: it was written by
/// strangers.
Future<ReadableMail> readMail(Uint8List source, CancelToken cancel) async {
  try {
    return await runKillable(
      _read,
      source,
      cancel: cancel,
      timeLimit: const Duration(seconds: 20),
    );
  } on TimeoutException {
    throw const ToolFailure(
      'The email is too complicated to read.',
      wasExecuted: true,
    );
  } on IsolateWorkFailed {
    throw const ToolFailure('The email could not be read.', wasExecuted: true);
  }
}

ReadableMail _read(Uint8List source) {
  final message = MailMessage.parse(source);
  final texts = [
    for (final (:text, :isHtml) in message.texts)
      isHtml
          ? readLetter((html: text, base: Uri.parse('about:blank'))).markdown
          : text,
  ];
  return (
    message: message,
    text: texts
        .map((text) => text.trim())
        .where((text) => text.isNotEmpty)
        .join('\n\n'),
  );
}
