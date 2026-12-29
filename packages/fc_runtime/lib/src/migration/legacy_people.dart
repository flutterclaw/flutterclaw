import 'package:fc_core/fc_core.dart';

import '../services/shared/text.dart';
import 'legacy_files.dart';

/// Who wrote to a messenger of version 1, as far as it kept that. The names are
/// empty where there are none: the first versions did not store them.
final class LegacyPeople {
  const LegacyPeople({this.approved = const {}, this._asked = const {}});

  factory LegacyPeople.on(
    LegacyFiles files,
    String channel, {
    void Function(String path)? onDamaged,
  }) {
    List<Object?> read(String list) {
      final path = 'credentials/$channel-$list.json';
      final file = files.readJson(path);
      if (file.isDamaged && file.value == null) onDamaged?.call(path);
      return file.value is List<Object?>
          ? file.value! as List<Object?>
          : const [];
    }

    return LegacyPeople(
      approved: {
        for (final person in read('allowFrom'))
          if (person is String && person.trim().isNotEmpty)
            person.trim(): ''
          else if (asJsonMap(person) case final json?)
            ?json.text('id'): _nameIn(json, 'name'),
      },
      asked: {
        for (final request in read('pairing'))
          if (asJsonMap(request) case final json?)
            ?json.text('senderId'): _nameIn(json, 'senderName'),
      },
    );
  }

  /// Those the user let in one by one, by their id.
  final Map<String, String> approved;

  /// Those who had a code, and waited for the user.
  final Map<String, String> _asked;

  static String _nameIn(JsonMap json, String field) =>
      shorten(oneLine(json.str(field) ?? ''), 80);

  /// The same people under the ids by which this version knows them.
  LegacyPeople withIds(String Function(String id) idOf) {
    Map<String, String> of(Map<String, String> people) => {
      for (final MapEntry(:key, :value) in people.entries) idOf(key): value,
    };
    return LegacyPeople(approved: of(approved), asked: of(_asked));
  }

  /// What those of [ids] called themselves whose name is known.
  Map<String, String> namesOf(Iterable<String> ids) => {
    for (final id in ids)
      id: ?[
        approved[id],
        _asked[id],
      ].where((name) => name != null && name.isNotEmpty).firstOrNull,
  };
}
