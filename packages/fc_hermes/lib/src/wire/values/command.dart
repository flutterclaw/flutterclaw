import 'dart:math' as math;

import 'package:fc_core/fc_core.dart';

/// The slash commands of a server.
final class HermesCommandCatalog {
  const HermesCommandCatalog({
    required this.commands,
    this.aliases = const {},
    this.retired = const {},
  });

  factory HermesCommandCatalog.fromJson(JsonMap json) {
    final details = json.object('commands') ?? const {};
    final completions = json.object('sub') ?? const {};
    final categories = <String, String>{};
    for (final category in json.objects('categories')) {
      final name = category.str('name') ?? '';
      for (final pair in _pairs(category)) {
        categories[pair.$1] = name;
      }
    }
    final canonical = json.object('canon') ?? const {};
    return HermesCommandCatalog(
      commands: [
        for (final (name, description) in _pairs(json))
          HermesCommand(
            name: name,
            description: description,
            category: categories[name],
            completions: [
              if (completions[name] case final List<Object?> items)
                for (final item in items)
                  if (item is String) item,
            ],
            argumentMode: asJsonMap(details[name])?.text('argument_mode'),
            runsOnServer:
                asJsonMap(details[name])?.boolean('slash_exec') ?? true,
          ),
      ],
      aliases: {
        for (final e in canonical.entries)
          if (e.value case final String target when target != e.key)
            e.key: target,
      },
      retired: {
        for (final e
            in (json.object('retired') ?? const <String, Object?>{}).entries)
          if (e.value case final String hint) e.key: hint,
      },
    );
  }

  final List<HermesCommand> commands;

  /// Alternative names and the command they stand for.
  final Map<String, String> aliases;

  /// Removed commands and what to tell somebody who types one.
  final Map<String, String> retired;

  static Iterable<(String, String)> _pairs(JsonMap json) sync* {
    for (final pair in json.list('pairs')) {
      if (pair case [final String name, final String description, ...]) {
        yield (name, description);
      }
    }
  }
}

/// One slash command.
final class HermesCommand {
  const HermesCommand({
    required this.name,
    required this.description,
    this.category,
    this.completions = const [],
    this.argumentMode,
    this.runsOnServer = true,
  });

  /// With the slash, for example `/compress`.
  final String name;
  final String description;
  final String? category;

  /// First words the command accepts.
  final List<String> completions;

  /// `text` or another hint; null if the command takes no argument.
  final String? argumentMode;

  /// False for commands that a client has to carry out itself.
  final bool runsOnServer;
}

/// What a slash command produced and what the client should do with it.
final class HermesCommandResult {
  const HermesCommandResult({
    required this.type,
    this.output,
    this.message,
    this.display,
    this.notice,
    this.target,
    this.goalResume,
    this.raw = const {},
  });

  factory HermesCommandResult.fromJson(JsonMap json) => HermesCommandResult(
    type: json.str('type') ?? 'exec',
    output: json.text('output'),
    message: json.text('message'),
    display: json.text('display'),
    notice: json.text('notice'),
    target: json.text('target'),
    goalResume: json.text('goal_resume'),
    raw: json,
  );

  /// `exec` shows [output]; `send` and `skill` submit [message] as a prompt,
  /// shown as [display]; `prefill` puts it into the composer; `alias` runs
  /// [target] instead.
  final String type;

  /// Markdown.
  final String? output;
  final String? message;
  final String? display;
  final String? notice;
  final String? target;

  /// Must be passed on when [message] is submitted.
  final String? goalResume;
  final JsonMap raw;
}

/// Suggestions while the user types.
final class HermesCompletions {
  const HermesCompletions({required this.items, this.replaceFrom = 0});

  /// Suggestions for [typed], which the server was asked about.
  factory HermesCompletions.fromJson(JsonMap json, {required String typed}) {
    // The server counts code points.
    final kept = String.fromCharCodes(
      typed.runes.take(math.max(0, json.integer('replace_from') ?? 0)),
    );
    // Some suggestions repeat the slash that stays.
    final slashes = kept == '/' ? 1 : 0;
    return HermesCompletions(
      items: [
        for (final item in json.objects('items'))
          if (item.str('text') case final String text)
            HermesCompletion(
              text: text.startsWith('/') ? text.substring(slashes) : text,
              display: item.text('display') ?? text,
              hint: item.text('meta'),
              kind: item.text('kind'),
            ),
      ],
      replaceFrom: kept.length,
    );
  }

  final List<HermesCompletion> items;

  /// Where in the typed text the chosen item goes, in UTF-16 units.
  final int replaceFrom;
}

/// One suggestion.
final class HermesCompletion {
  const HermesCompletion({
    required this.text,
    required this.display,
    this.hint,
    this.kind,
  });

  final String text;
  final String display;
  final String? hint;
  final String? kind;
}
