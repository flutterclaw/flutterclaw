import 'dart:convert';

import '../../store/ledger_store.dart' show MetaStore;
import 'web_address.dart';

/// The pages a routine opens of its own accord, such as a service for the
/// weather: a run has opened them before it read anything of others, at a time
/// when no earlier run had named their site after such text.
///
/// They are kept, because soon they stand in everything a run begins with: in
/// what the earlier ones told and in the notes of the routine. Then nobody could
/// say any more who came up with them.
final class RoutinePages {
  const RoutinePages(this._meta, this._jobId);

  static String keyOf(String jobId) => 'cron.pages.$jobId';

  /// More than a routine has services.
  static const int _most = 100;

  final MetaStore _meta;
  final String _jobId;

  /// Whether anything was noted yet, even that there is none.
  bool get isBegun => _meta.read(keyOf(_jobId)) != null;

  /// Whether [url] is one of these pages, or differs from one only in its
  /// parameters, in a date or in the last part of its path. The rest of the site
  /// can belong to somebody else, as with forms and documents.
  bool has(Uri url) => _all.contains(_placeOf(url));

  void add(Iterable<Uri> urls) {
    final known = _all;
    final now = {...known, for (final url in urls) ?_placeOf(url)};
    if (now.length == known.length && isBegun) return;
    _meta.write(
      keyOf(_jobId),
      jsonEncode([...now.skip(now.length > _most ? now.length - _most : 0)]),
    );
  }

  Set<String> get _all => switch (_meta.read(keyOf(_jobId))) {
    final text? => {...(jsonDecode(text) as List<Object?>).cast<String>()},
    null => const {},
  };

  /// The site of [url] with the folder of its page, or with the page when no
  /// folder has a name.
  static String? _placeOf(Uri url) {
    final site = WebAddress.of(url)?.site;
    if (site == null) return null;
    final parts = [
      for (final part in url.path.split('/'))
        if (part.isNotEmpty) part.replaceAll(_partOfDate, '0'),
    ];
    final folders = parts.take(parts.isEmpty ? 0 : parts.length - 1);
    final isInFolder = folders.any((part) => part.contains(_notOfDate));
    return '$site/${(isInFolder ? folders : parts).join('/')}';
  }

  static final RegExp _partOfDate = RegExp(r'(?<!\d)(?:\d{1,4}|20\d{6})(?!\d)');
  static final RegExp _notOfDate = RegExp('[^0._-]');
}
