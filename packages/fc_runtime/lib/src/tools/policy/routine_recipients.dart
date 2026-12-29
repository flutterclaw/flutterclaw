import '../../api/prompt.dart' show DeliveryTarget;
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../addresses/given_addresses.dart';
import '../tool_traits.dart';
import 'own_request_rule.dart';
import 'surface_resolver.dart';

/// Whom the user has chosen to hear from a routine.
///
/// A routine that reads the news and sends them is what routines are for, so its
/// permission holds after it has read text of others. Such text can still tell
/// the agent what to do. It must not decide who gets something, so that has to
/// come from the user: from the task, or from what they have set up.
final class RoutineRecipients implements ChosenRecipients {
  RoutineRecipients(
    this._kernel,
    this._given,
    this._ownRequests,
    this._context,
    this._origin,
  );

  final Kernel _kernel;
  final GivenAddresses _given;
  final OwnRequestRule _ownRequests;
  final ToolContext _context;
  final Origin _origin;

  String get _sessionId => _origin.sessionId ?? _context.sessionId ?? '';

  @override
  DeliveryTarget? get resultsGoTo {
    final cron = _kernel.store.cron;
    final jobId = cron.jobOf(_sessionId);
    return jobId == null ? null : cron.find(jobId)?.deliver;
  }

  @override
  bool names(String words) => _kernel.store.transcript
      .allSaid(_sessionId)
      .any((text) => namesInTask(words.trim(), text));

  @override
  bool namesNumber(String digits) =>
      digits.length >= _shortestNumber &&
      _kernel.store.transcript
          .allSaid(_sessionId)
          .any(
            (text) => _number
                .allMatches(text)
                .any((match) => _digitsOf(match[0]!) == _digitsOf(digits)),
          );

  @override
  bool gives(Uri url) =>
      _given.isOfUser(_sessionId, url) ||
      _ownRequests.isAllowedSite(url, _context, _origin);

  @override
  bool isWritten(Uri url) => gives(url) || _given.isGiven(_sessionId, url);

  /// Shorter ones are times, prices and dates.
  static const int _shortestNumber = 7;
  static final RegExp _number = RegExp(r'\+?\d[\d ()./\u00a0-]{5,}\d');

  static String _digitsOf(String text) =>
      text.replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp('^00'), '');
}

/// Whether [task] has [words] as words of their own: "Ana" is not in "Canada".
/// Some languages write the next word without a space.
bool namesInTask(String words, String task) {
  if (words.isEmpty) return false;
  final before = _isJoined.hasMatch(words[0]) ? '' : r'(?<![\p{L}\p{N}])';
  final after = _isJoined.hasMatch(words[words.length - 1])
      ? ''
      : r'(?![\p{L}\p{N}])';
  return RegExp(
    '$before${RegExp.escape(words)}$after',
    unicode: true,
    caseSensitive: false,
  ).hasMatch(task);
}

final RegExp _isJoined = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}'
  r'\p{Script=Thai}]',
  unicode: true,
);
