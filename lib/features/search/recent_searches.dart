import 'dart:convert';

import 'package:fc_client/fc_client.dart' show Live;

import '../../app/state/preferences.dart';

/// What the user searched for before. Stays on this phone.
final class RecentSearches {
  RecentSearches(Preferences preferences)
    : _kept = preferences.text('search_recent');

  static const int most = 8;

  final Preference<String?> _kept;

  Live<String?> get changes => _kept;

  /// Newest first.
  List<String> get all {
    try {
      return switch (jsonDecode(_kept.value ?? '[]')) {
        final List<Object?> queries => queries.whereType<String>().toList(),
        _ => const [],
      };
    } on FormatException {
      return const [];
    }
  }

  /// One that goes on where another one stopped takes its place: people open a
  /// hit, come back, and type a letter more.
  void add(String query) {
    final text = query.trim();
    if (text.length < 2) return;
    final small = text.toLowerCase();
    _keep([
      text,
      for (final other in all)
        if (!small.startsWith(other.toLowerCase())) other,
    ]);
  }

  void remove(String query) => _keep([
    for (final other in all)
      if (other != query) other,
  ]);

  void clear() => _kept.value = null;

  void _keep(List<String> queries) => _kept.value = queries.isEmpty
      ? null
      : jsonEncode(queries.take(most).toList());
}
