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
    this.trainsOnChats = false,
    this.isUnreachable = false,
    this.question,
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

  /// The machine says that the company behind it trains on what people write.
  /// Nobody gets it without having agreed.
  final bool trainsOnChats;

  /// Its provider did not answer the machine, so that the list of its models can
  /// be old.
  final bool isUnreachable;

  /// What the user has to agree to before a new chat may use it, for example
  /// that its maker learns from what one writes. Null when there is nothing. A
  /// chat that exists asks at the change.
  final String? question;
}

@immutable
final class ModelMenu {
  const ModelMenu({
    this.options = const [],
    this.defaultId,
    this.defaultProvider,
  });

  /// Those that can be used, grouped by provider.
  final List<ModelOption> options;
  final String? defaultId;

  /// Null when the machine does not say it apart from [defaultId].
  final String? defaultProvider;

  /// What answers when nobody chose a model. Null when its account is gone.
  ModelOption? get usual => find(defaultId, provider: defaultProvider);

  /// Whether each id begins with its account, as on the phone.
  bool get _namesProviders =>
      options.every((option) => option.id.startsWith('${option.provider}/'));

  /// The option that [id] means, also when it names the model without its
  /// provider, as chats, agents and routines of some machines do.
  ///
  /// Several accounts can have the same model. With [provider] only the one of
  /// that account is meant, or none. A server of others can call an account one
  /// way in its menu and another way in its chats: then the name alone counts.
  ModelOption? find(String? id, {String? provider}) {
    if (id == null) return null;
    ModelOption? first(bool Function(ModelOption option) test) =>
        options.where(test).firstOrNull;
    final own = options.where((option) => option.provider == provider);
    if (provider != null && (own.isNotEmpty || _namesProviders)) {
      return own.where((option) => option.id == id).firstOrNull ??
          own.where((option) => option.id == '$provider/$id').firstOrNull;
    }
    return first((option) => option.id == id) ??
        first((option) => option.id == '${option.provider}/$id') ??
        first((option) => option.id.endsWith('/$id'));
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
