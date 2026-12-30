import 'package:meta/meta.dart';

import 'live.dart';

/// A model that can be chosen for a chat.
@immutable
final class ModelOption {
  const ModelOption({
    required this.id,
    required this.name,
    required this.provider,
    this.providerName,
    this.efforts = const [],
    this.seesImages,
    this.contextWindow,
    this.price,
    this.isFeatured = false,
    this.isListed = true,
    this.warning,
  });

  /// As the machine wants it back.
  final String id;

  /// For people, such as "Claude Sonnet 5.6".
  final String name;
  final String provider;
  final String? providerName;

  /// How hard it can think, weakest first. Empty when that cannot be chosen.
  final List<String> efforts;

  /// Null when unknown.
  final bool? seesImages;
  final int? contextWindow;

  /// Dollars for a million tokens it reads, and for a million it writes. Null
  /// when the machine does not say it.
  final ({double input, double output})? price;

  /// The machine recommends it.
  final bool isFeatured;

  /// False for one that is in use although its provider does not list it, or not
  /// any more.
  final bool isListed;

  /// Something the machine says about it, such as that the account is missing.
  final String? warning;
}

@immutable
final class ModelMenu {
  const ModelMenu({this.options = const [], this.defaultId});

  /// Those that can be used, grouped by provider.
  final List<ModelOption> options;
  final String? defaultId;

  /// The option that [id] means, also when it names the model without its
  /// provider, as chats, agents and routines of some machines do.
  ModelOption? find(String? id) {
    if (id == null) return null;
    for (final option in options) {
      if (option.id == id) return option;
    }
    final ending = '/$id';
    for (final option in options) {
      if (option.id.endsWith(ending)) return option;
    }
    return null;
  }
}

/// The models of one machine.
abstract interface class ModelBook {
  Live<ModelMenu> get menu;

  /// Loads the menu when nobody did so recently, or always with [force].
  Future<void> refresh({String? agentId, bool force = false});
}

/// A command that starts with a slash.
@immutable
final class CommandOption {
  const CommandOption({
    required this.name,
    this.description,
    this.argumentHint,
    this.category,
    this.aliases = const [],
    this.isSkill = false,
    this.worksHere = true,
  });

  /// Without the slash.
  final String name;
  final String? description;

  /// Such as `<minutes>`. Null when it takes none.
  final String? argumentHint;
  final String? category;
  final List<String> aliases;
  final bool isSkill;

  /// The machine only does it in a program of its own, such as its terminal, and
  /// refuses it here. It is no message to the agent either.
  final bool worksHere;
}
