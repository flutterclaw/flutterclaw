import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../shared/atomic_file.dart';
import 'revoked_list.g.dart';

/// Repositories at GitHub that are known for harmful skills, as `owner/repo`.
///
/// The list came with the app, and what was published since then is in a file. Both
/// count. An instance is for one look: it reads the file once, when it needs it.
final class RevokedSkills {
  RevokedSkills(String home) : _path = p.join(home, 'revoked-skills.json');

  /// Where Hermes publishes its list.
  static final Uri source = Uri.https(
    'hermes-assets.nousresearch.com',
    '/api/revoked-skills.json',
  );

  static final Set<String> _shipped = {...revokedList.trim().split('\n')};
  static final RegExp _repository = RegExp(
    r'^[a-z0-9][a-z0-9-]{0,99}/[a-z0-9._-]{1,100}$',
  );

  /// Beside the skills and not in the cache: what is known to be harmful must not
  /// come back because the system made room.
  final String _path;
  late final JsonMap _saved =
      tryDecodeJsonObject(readRegularText(_path)) ?? const {};
  late final Set<String> _later = {..._saved.strings('repositories')};

  bool contains(String? repository) {
    if (repository == null) return false;
    final name = _plain(repository);
    return _shipped.contains(name) || _later.contains(name);
  }

  /// Whether somebody has asked for the list within a day.
  bool isFresh(DateTime now) => switch (_saved.number('checked_at')) {
    final at? =>
      now.difference(dateTimeFromEpochSeconds(at)).abs() <
          const Duration(days: 1),
    null => false,
  };

  /// Keeps the published [list]. True when it names repositories that were not
  /// known here.
  bool save(JsonMap list, {required DateTime now}) {
    final published = repositoriesIn(list);
    // Not the list, whatever the server sent.
    if (published.isEmpty) return false;
    final later = published.difference(_shipped);
    writeJsonAtomically(_path, {
      'checked_at': now.epochSeconds,
      'repositories': later.toList()..sort(),
    });
    return !_later.containsAll(later);
  }

  /// The repositories that a published [list] names. An entry can name a skill by
  /// its hash instead, which is one that only Hermes computes.
  static Set<String> repositoriesIn(JsonMap list) => {
    for (final entry in list.objects('revoked'))
      if (_plain(entry.str('repo') ?? '') case final name
          when _repository.hasMatch(name))
        name,
  };

  static String _plain(String repository) =>
      repository.trim().toLowerCase().replaceFirst(RegExp(r'\.git$'), '');
}
