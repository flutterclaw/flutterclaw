import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../shared/later_part.dart';
import '../shared/markdown.dart';
import '../shared/send_trouble.dart';
import '../shared/split.dart';
import '../shared/written_out.dart';
import 'whatsapp_files.dart';
import 'whatsapp_format.dart';
import 'whatsapp_memory.dart';

/// Sends one message of WhatsApp. Null when it went out, or why not.
typedef SendOne = Future<SendOutcome?> Function(
  WaChatId chat,
  WaOutgoing message,
  CancelToken cancel,
);

/// Turns the messages of the core into those of WhatsApp.
final class WhatsAppOutbound {
  WhatsAppOutbound({
    required this._memory,
    required this._pace,
    required this._send,
    required this._signature,
    required this._why,
  });

  /// What WhatsApp takes as the text below a picture.
  static const int _maxCaption = 1024;

  final WhatsAppMemory _memory;
  final SendingPace _pace;
  final SendOne _send;

  /// Written above answers where the agent writes with the name of somebody else,
  /// or empty.
  final String Function() _signature;
  final String Function(SendTrouble trouble) _why;

  /// Sends [message] to [chat], with the signature if [isSigned].
  Future<SendOutcome> send(
    WaChatId chat,
    OutgoingMessage message, {
    required bool isSigned,
    required CancelToken cancel,
  }) async {
    final files = <WaUpload>[];
    var bytes = 0;
    for (final part in message.media) {
      final (upload, trouble) = await readWhatsAppUpload(
        part.blob.path,
        mimeType: part.mimeType,
        name: part.name,
      );
      if (upload == null) return SendRefused(_why(trouble!));
      files.add(upload);
      bytes += upload.content.length;
      if (bytes > maxWhatsAppUpload) {
        return SendRefused(_why(SendTrouble.tooLarge));
      }
    }
    final texts = textsOf(message.text, isSigned: isSigned);
    if (texts.isEmpty && files.isEmpty) {
      return SendRefused(_why(SendTrouble.empty));
    }
    final caption = _takeCaption(texts, files);
    final units = [
      for (final text in texts) (text: text, file: null),
      for (final (i, file) in files.indexed)
        (text: i == 0 ? caption : '', file: file),
    ];
    final sent = <String>[];
    for (final (i, unit) in units.indexed) {
      final outgoing = WaOutgoing(
        id: newWaMessageId(),
        text: unit.text,
        file: unit.file,
        quoted: i == 0 ? _memory.quote(message.target.replyTo, chat) : null,
      );
      Future<SendOutcome?> attempt() => _attempt(chat, outgoing, cancel);
      final failure = i == 0
          ? await attempt()
          : await sendLaterPart(attempt, cancel: cancel);
      if (failure != null) {
        // Sending everything again would repeat what already arrived.
        return i == 0 ? failure : SendUncertain(_why(SendTrouble.onlyPart));
      }
      sent.add(outgoing.id);
    }
    return SendSucceeded(sent);
  }

  Future<SendOutcome?> _attempt(
    WaChatId chat,
    WaOutgoing message,
    CancelToken cancel,
  ) async {
    if (cancel.isCancelled) return SendDeferred(_why(SendTrouble.interrupted));
    if (_pace.take() case final wait?) {
      return SendDeferred(_why(SendTrouble.mustWait), retryAfter: wait);
    }
    return _send(chat, message, cancel);
  }

  /// [markdown] as WhatsApp writes it, in parts that fit a message each.
  List<String> textsOf(String markdown, {required bool isSigned}) {
    final parts = splitRichText(
      writtenOut(parseMarkdown(markdown)),
      limit: maxWhatsAppText,
    );
    return [
      for (final (i, part) in parts.indexed)
        '${isSigned && i == 0 ? _signature() : ''}${whatsAppMarkup(part)}',
    ];
  }

  /// Takes a short text out of [texts] to stand below the first of [files].
  static String _takeCaption(List<String> texts, List<WaUpload> files) {
    if (texts.length != 1 || texts.single.length > _maxCaption) return '';
    return switch (files.firstOrNull?.kind) {
      WaFileKind.image ||
      WaFileKind.video ||
      WaFileKind.document => texts.removeLast(),
      _ => '',
    };
  }
}

/// Keeps the agent from writing faster than a busy person, which is what gets a
/// number blocked.
final class SendingPace {
  SendingPace(this._clock);

  static const int _most = 20;
  static const Duration _within = Duration(minutes: 1);

  final Clock _clock;
  final List<Duration> _times = [];

  /// Counts a message that goes out now, or returns how long it has to wait.
  Duration? take() {
    final now = _clock.elapsed();
    _times.removeWhere((time) => now - time >= _within);
    if (_times.length >= _most) return _within - (now - _times.first);
    _times.add(now);
    return null;
  }
}
