import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../store/cron_event_store.dart';
import '../../tools/files/text_decoding.dart';
import '../../tools/files/workspace_path.dart';
import '../../tools/net/safe_http.dart';
import '../../tools/tool_failure.dart';
import '../../tools/web/web_page.dart';
import '../../tools/web/web_region.dart';
import 'mail_look.dart';
import 'text_changes.dart';

/// What one look at a page or a file found.
sealed class LookResult {
  const LookResult();
}

/// The server or the file system says that nothing changed.
final class SameAsBefore extends LookResult {
  const SameAsBefore();
}

/// What is there now.
final class Seen extends LookResult {
  const Seen({required this.content, required this.marks, this.modifiedAt});

  /// The readable text, cut to a length that can be kept.
  final String content;

  /// To recognize the same state without reading it.
  final JsonMap marks;

  /// Only for files.
  final DateTime? modifiedAt;
}

/// New things since the marks of the last look, which need no comparing.
final class Arrived extends LookResult {
  const Arrived({required this.marks, required this.news});

  final JsonMap marks;

  /// What came, a line each. Null when it was nothing that counts, or at the
  /// first look.
  final String? news;
}

/// Nothing could be seen. [reason] is for the user.
final class NotSeen extends LookResult {
  const NotSeen(this.reason);

  final String reason;
}

/// Looks at what routines watch.
final class CronLooks {
  CronLooks(this._kernel, {this._givenHttp});

  final Kernel _kernel;
  final SafeHttp? _givenHttp;
  SafeHttp? _http;

  /// Enough for a long page. What comes after it is compared by its digest.
  static const int _maxContent = 100000;
  static const int _maxFile = 5 * 1024 * 1024;

  static final RegExp _words = RegExp(r'[\p{L}\p{N}]', unicode: true);

  void close() {
    if (_givenHttp == null) _http?.close();
    _http = null;
  }

  Future<LookResult> look(
    CronJob job,
    LooksAgain trigger, {
    required CronWatch? before,
    required CancelToken cancel,
  }) async => switch (trigger) {
    final PageChanged page => await _page(page, before?.marks, cancel),
    FileChanged(:final path) => _file(job.agentId, path, before?.marks),
    MailCame() => await lookForMail(_kernel, trigger, before?.marks, cancel),
  };

  Future<LookResult> _page(
    PageChanged trigger,
    JsonMap? marks,
    CancelToken cancel,
  ) async {
    // Right after the start of the app the phone may not have said its language
    // yet. Then the last one counts, because another one is a new beginning.
    final locale = _kernel.host.status.locale;
    final language = locale == null
        ? marks?.str('language') ?? WebRegion.unknown.acceptLanguage
        : WebRegion.of(locale).acceptLanguage;
    // What another version of the reader left, or what was asked for in another
    // language, cannot be compared, so the page is asked for in full.
    final isComparable =
        marks?.integer('reader') == pageReader &&
        marks?.str('language') == language;
    final known = isComparable ? marks : null;
    try {
      final response = await (_http ??= _givenHttp ?? SafeHttp()).send(
        'GET',
        trigger.url,
        cancel: cancel,
        // Only this server at home, and only for the routine it was agreed for.
        reach: trigger.isHome
            ? ConfiguredReach(trigger.url)
            : const PublicReach(),
        headers: {
          ...pageHeaders(language),
          'If-None-Match': ?known?.str('etag'),
          'If-Modified-Since': ?known?.str('modified'),
        },
      );
      if (response.status == HttpStatus.notModified) {
        response.discard();
        return const SameAsBefore();
      }
      final page = await pageOf(response, cancel: cancel);
      // Nothing compared with nothing would never be news. What the server says
      // to recognize this state is not kept, or it would count as seen.
      if (page.sizes != null && !_words.hasMatch(page.text)) {
        return NotSeen(
          _kernel.say(
            'The page has no text that can be read without a browser.',
          ),
        );
      }
      return _seen(page.text, {
        'reader': pageReader,
        'language': language,
        'etag': ?response.header(HttpHeaders.etagHeader),
        'modified': ?response.header(HttpHeaders.lastModifiedHeader),
      });
    } on SafeHttpException catch (error) {
      return _notSeen(error.message);
    } on ToolFailure catch (error) {
      return _notSeen(error.message);
    } on HttpException {
      return _notSeen('The connection was lost.');
    } on SocketException {
      return _notSeen('The connection was lost.');
    }
  }

  NotSeen _notSeen(String details) => NotSeen(
    _kernel.say('The page could not be read. Details: {details}', {
      'details': details,
    }),
  );

  LookResult _file(String agentId, String path, JsonMap? marks) {
    try {
      final paths = WorkspacePaths(requireAgent(_kernel, agentId).workspace);
      final resolved = paths.resolve(path);
      final stat = FileStat.statSync(resolved);
      if (stat.type == FileSystemEntityType.notFound) {
        return const Seen(content: '', marks: {'exists': false});
      }
      final state = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
      if (marks?.str('state') == state) return const SameAsBefore();
      final bytes = paths.readRegularFile(resolved, maxBytes: _maxFile);
      final isWhole = stat.size <= bytes.length;
      final text = decodeText(bytes, isCut: !isWhole)?.text;
      return _seen(text ?? '', {
        'exists': true,
        'state': state,
        if (text == null || !isWhole)
          'digest': '${stat.size}:${sha256.convert(bytes)}',
      }, modifiedAt: stat.modified.toUtc());
    } on WorkspacePathException catch (error) {
      return NotSeen(error.message);
    } on FileSystemException {
      return NotSeen(_kernel.say('The file could not be read.'));
    }
  }

  static Seen _seen(String text, JsonMap marks, {DateTime? modifiedAt}) {
    final content = readableLines(text);
    if (content.length <= _maxContent) {
      return Seen(content: content, marks: marks, modifiedAt: modifiedAt);
    }
    return Seen(
      content: content.substring(0, _maxContent),
      marks: {'digest': '${sha256.convert(utf8.encode(content))}', ...marks},
      modifiedAt: modifiedAt,
    );
  }
}

/// Whether there is nothing to compare [seen] with: it is the first look, or the
/// last one read the page with another version of our reader or asked for another
/// language. Then even the same page has another text, and no routine may run for
/// that.
bool isFirstLook(CronWatch? before, Seen seen) =>
    before?.content == null ||
    before?.marks?['reader'] != seen.marks['reader'] ||
    before?.marks?['language'] != seen.marks['language'];

/// What a reader should know about the difference between the last look and
/// [seen], or null when there is none that counts.
String? changesSince(CronWatch before, Seen seen, {String? filter}) {
  final changes = textChanges(
    before.content ?? '',
    seen.content,
    filter: filter,
  );
  if (changes != null || filter != null) return changes;
  final had = before.marks ?? const {};
  if (had['exists'] != seen.marks['exists']) {
    return seen.marks['exists'] == false
        ? 'The file is gone.'
        : 'The file is there now, and it is empty.';
  }
  return had['digest'] != seen.marks['digest']
      ? 'It changed in a part that is not text or further down than what is '
            'compared line by line.'
      : null;
}
