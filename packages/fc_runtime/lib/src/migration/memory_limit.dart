import 'dart:math';

/// The two documents with what an agent knows, and how much fits into them.
enum MemoryLimit {
  memory('MEMORY.md', setting: 'memory_char_limit', standard: 2200),
  user('USER.md', setting: 'user_char_limit', standard: 1375);

  const MemoryLimit(
    this.fileName, {
    required this.setting,
    required this.standard,
  });

  /// The largest limit there is. Version 1 put as much of each document into
  /// every prompt, and cut off the rest.
  static const int most = 20000;

  /// The document, in the directory `memories` of an agent.
  final String fileName;

  /// In the section `memory` of the settings.
  final String setting;

  /// The limit while nobody has set one, in characters.
  final int standard;

  /// The limit with which [size] characters fit, and as many new ones as a new
  /// agent can write down. Null when the usual one is enough.
  int? limitFor(int size) => size <= standard
      ? null
      : min(most, ((size + standard) / 100).ceil() * 100);
}
