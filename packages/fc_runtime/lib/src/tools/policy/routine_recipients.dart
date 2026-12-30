import '../../api/prompt.dart' show DeliveryTarget;
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../addresses/given_addresses.dart';
import '../addresses/web_address.dart';
import '../tool_traits.dart';
import 'mail_address_in_task.dart';
import 'own_request_rule.dart';
import 'surface_resolver.dart';
import 'task_numbers.dart';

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
  bool namesMail(String address) => _kernel.store.transcript
      .allSaid(_sessionId)
      .any((text) => namesMailAddress(address, text));

  @override
  bool namesNumber(String digits) => _kernel.store.transcript
      .allSaid(_sessionId)
      .any((text) => hasNumber(text, digits));

  @override
  bool gives(Uri url) =>
      _given.isOfUser(_sessionId, url) ||
      _ownRequests.isAllowedSite(url, _context, _origin);

  @override
  bool isWritten(Uri url) => gives(url) || _given.isGiven(_sessionId, url);

  /// The site the user would have to allow before [url] counts as chosen: its own,
  /// or one whose address is a part of it. Null when that would not do.
  String? missingSite(Uri url) {
    final address = WebAddress.of(url);
    if (address == null || !const {'https', 'http'}.contains(url.scheme)) {
      return null;
    }
    final start = Uri.parse('https://${address.site}/');
    if (!_ownRequests.isAllowedSite(start, _context, _origin)) {
      return address.site;
    }
    return _ownRequests.siteBehind(url, _context, _origin);
  }

  /// For the model, when [tool] does not go on after text of others: because of
  /// [obstacle], which is about whom it would reach, or because it never does.
  /// With [site] the user can allow that website instead. `run_report.dart` of
  /// the app finds the tool and the site in it.
  static String refusalOf(String tool, String? obstacle, {String? site}) =>
      obstacle == null
      ? 'Nobody is here to look at $tool after text from others. Such text is '
            'in this conversation, so a routine does not do this any more in '
            'this run, and no permission changes that. Do the rest of the task, '
            'and say in your answer what was left out.'
      : 'Nobody is here to let $tool reach somebody new'
            '${site == null ? '' : ' at $site'}. Text from others is in '
            'this conversation, so $obstacle';

  /// For the model, when the user has not allowed [tool] for the routine, or
  /// [isChanged] since. The app finds the tool in it as well.
  static String notAllowed(String tool, {bool isChanged = false}) =>
      'Nobody is here to allow $tool. The user can allow it for this routine in '
      'its settings.${isChanged ? ' It is new, or its server has changed it, and '
                'text from others is in this conversation.' : ''}';
}

/// Whether [task] has [words] as words of their own: "Ana" is not in "Canada".
/// Some languages write the next word without a space.
bool namesInTask(String words, String task) {
  if (words.isEmpty) return false;
  final before = joinedLetter.hasMatch(words[0]) ? '' : r'(?<![\p{L}\p{N}])';
  final after = joinedLetter.hasMatch(words[words.length - 1])
      ? ''
      : r'(?![\p{L}\p{N}])';
  return RegExp(
    '$before${RegExp.escape(words)}$after',
    unicode: true,
    caseSensitive: false,
  ).hasMatch(task);
}

/// A letter of a language that writes words without a space between them, or with
/// endings that have none.
final RegExp joinedLetter = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}'
  r'\p{Script=Thai}]',
  unicode: true,
);
