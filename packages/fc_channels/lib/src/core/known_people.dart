import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show KeyValueStore;

import '../adapter/channel_event.dart';

typedef _Person = ({Set<String> aliases, String? chat});

/// Which ids belong to one person, and where that person writes in private.
///
/// The settings of a channel may name somebody by another id than the one they
/// write under, such as their number on Signal. On Discord and Slack a private
/// chat has an id of its own. What arrives tells what belongs together. It is
/// kept for the people in the settings: the agent has to find its owner before
/// they write again.
///
/// A number can change hands. So the latest message of somebody says which ids
/// are theirs, and an id belongs to nobody but whoever wrote with it last.
final class KnownPeople {
  KnownPeople(
    this._storage,
    String channel, {
    required this._named,
    required this._onChanged,
  }) : _key = 'channels.$channel.people' {
    final stored = tryDecodeJsonObject(_storage.read(_key)) ?? const {};
    for (final id in stored.keys) {
      if (stored.object(id) case final person?) {
        _people[id] = (
          aliases: {...person.strings('aliases')},
          chat: person.str('chat'),
        );
      }
    }
  }

  final KeyValueStore _storage;

  /// The ids in the settings.
  final Set<String> Function() _named;
  final void Function() _onChanged;
  final String _key;

  /// By the id under which they write.
  final Map<String, _Person> _people = {};

  /// Learns who wrote [event] and where.
  void learn(ChannelEvent event) {
    // Other events can name somebody by only one of their ids.
    if (event is! MessageReceived) return;
    final MessageReceived(:chat, sender: SenderRef(:id, :aliases)) = event;
    final known = _people[id];
    var place = chat.kind == ChatKind.direct ? chat.id : known?.chat;
    if (known != null &&
        known.chat == place &&
        known.aliases.length == aliases.length &&
        known.aliases.containsAll(aliases)) {
      return;
    }
    final ids = {id, ...aliases};
    var isNew = false;
    for (final MapEntry(key: other, value: person)
        in _people.entries.toList()) {
      if (other == id) continue;
      if (ids.contains(other)) {
        // It is the same person, of whom less was known.
        place ??= person.chat;
        _people.remove(other);
        isNew = true;
      } else if (person.aliases.any(ids.contains) ||
          (place != null && person.chat == place)) {
        _people[other] = (
          aliases: person.aliases.difference(ids),
          chat: person.chat == place ? null : person.chat,
        );
        isNew = true;
      }
    }
    final isMore = aliases.isNotEmpty || (place != null && place != id);
    if (known != null || (isMore && _named().any(ids.contains))) {
      _people[id] = (aliases: {...aliases}, chat: place);
      isNew = true;
    }
    if (isNew) _save();
  }

  /// [people] with every other id of theirs, and those of their private chats.
  Set<String> idsOf(Set<String> people) => {
    ...people,
    for (final MapEntry(key: id, value: person) in _people.entries)
      if (people.contains(id) || person.aliases.any(people.contains)) ...{
        id,
        ...person.aliases,
        ?person.chat,
      },
  };

  /// The other ids of whoever writes as [id].
  Set<String> aliasesOf(String id) => _people[id]?.aliases ?? const {};

  /// Forgets everything once nobody is named, as after the owner removed the
  /// channel.
  void settle() {
    if (_people.isNotEmpty && _named().isEmpty) clear();
  }

  void clear() {
    if (_people.isEmpty) return;
    _people.clear();
    _save();
  }

  /// Whoever was taken out of the settings stays until something else is
  /// learned: the owner may take that back, or name them by another id.
  void _save() {
    final named = _named();
    _people.removeWhere(
      (id, person) =>
          !named.contains(id) && !person.aliases.any(named.contains),
    );
    _storage.write(
      _key,
      _people.isEmpty
          ? null
          : canonicalJson({
              for (final MapEntry(key: id, value: person) in _people.entries)
                id: {
                  'aliases': [...person.aliases],
                  'chat': ?person.chat,
                },
            }),
    );
    _onChanged();
  }
}
