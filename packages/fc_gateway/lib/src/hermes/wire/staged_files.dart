import 'dart:collection';

import 'package:fc_runtime/fc_runtime.dart';

/// Files a client added to its next message, for clients that upload first and
/// then send a prompt without naming the files.
///
/// It remembers what went with the last prompts, so a prompt that is sent again
/// after a lost answer is the same prompt.
final class StagedFiles {
  /// As many as Hermes takes with one message.
  static const int maxPerPrompt = 10;
  static const int _maxRemembered = 64;

  final Map<String, List<Attachment>> _waiting = {};
  final LinkedHashMap<(String, String), List<Attachment>> _sent =
      LinkedHashMap();

  int count(String sessionId) => _waiting[sessionId]?.length ?? 0;

  /// Returns how many wait now.
  int add(String sessionId, Attachment file) {
    final files = _waiting.putIfAbsent(sessionId, () => [])..add(file);
    return files.length;
  }

  List<Attachment> filesFor(String sessionId, String submissionId) =>
      _sent[(sessionId, submissionId)] ?? [...?_waiting[sessionId]];

  /// The prompt was taken with [files], which wait no longer.
  void sent(String sessionId, String submissionId, List<Attachment> files) {
    if (_sent.containsKey((sessionId, submissionId))) return;
    _sent[(sessionId, submissionId)] = files;
    if (_sent.length > _maxRemembered) _sent.remove(_sent.keys.first);
    final waiting = _waiting[sessionId]
      ?..removeWhere((file) => files.any((other) => other.id == file.id));
    if (waiting?.isEmpty ?? false) _waiting.remove(sessionId);
  }

  void clear(String sessionId) => _waiting.remove(sessionId);

  void close() {
    _waiting.clear();
    _sent.clear();
  }
}
