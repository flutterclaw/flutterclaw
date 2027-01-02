import 'package:fc_client/fc_client.dart' show AgentSummary, Fleet, MachineKind;
import 'package:fc_design/fc_design.dart';

import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../accounts/free_or_paid.dart';

/// How the first agent talks. More than that is written on its personality page.
enum Character { calm, warm, witty }

extension CharacterWords on Words {
  String character(Character character) => switch (character) {
    Character.calm => welcomeCalm,
    Character.warm => welcomeWarm,
    Character.witty => welcomeWitty,
  };

  /// How it introduces itself, in quotation marks.
  String hello(Character character, String name) => switch (character) {
    Character.calm => welcomeCalmHello(name),
    Character.warm => welcomeWarmHello(name),
    Character.witty => welcomeWittyHello(name),
  };

  /// What makes the model be like that.
  String soulOf(Character character, String name) =>
      welcomeSoul(name, switch (character) {
        Character.calm => welcomeSoulCalm,
        Character.warm => welcomeSoulWarm,
        Character.witty => welcomeSoulWitty,
      });

  /// Whether [text] is what [soulOf] writes, for whatever name.
  bool isSoul(String text) => Character.values.any((character) {
    final parts = soulOf(character, _anyName).split(_anyName);
    return text.startsWith(parts.first) && text.endsWith(parts.last);
  });

  /// Names a first agent could have.
  List<String> get nameIdeas => [
    // Translators may write the comma of their language.
    for (final name in welcomeNameIdeas.split(RegExp('[,،、，]')))
      if (name.trim().isNotEmpty) name.trim(),
  ];

  static const _anyName = '\u0000';
}

/// Gives the agent that the phone made for itself a name and a character, or
/// creates one if there is none.
///
/// The document comes first: should the app end in between, the agent still
/// counts as new and the user is asked once more. [isOurs] tells a document that
/// was written then from one the user has, which stays.
Future<AgentProfile> saveFirstAgent(
  PhoneAgents agents, {
  required AgentProfile? blank,
  required String name,
  required AgentHue hue,
  required String soul,
  required bool Function(String soul) isOurs,
}) async {
  if (blank == null) {
    return agents.create(AgentDraft(name: name, hue: hue.index, soul: soul));
  }
  final before = await agents.readDocument(blank.id, AgentDocument.soul);
  if (before.trim().isEmpty || isOurs(before)) {
    await agents.writeDocument(blank.id, AgentDocument.soul, soul);
  }
  return agents.save(blank.copyWith(name: name, hue: hue.index));
}

/// Takes the model of the agent from this account, unless it already does, or
/// somebody chooses another model meanwhile. An account that may have no credit
/// begins with a free one, as on the page where it was connected.
Future<void> useForNewAgent(Accounts accounts, String providerId) async {
  final models = accounts.models;
  final model = models.value.model;
  if (model?.provider == providerId) return;
  final offered = await accounts.modelsOf(providerId);
  final best = offered.where((info) => !info.trainsOnChats).firstOrNull;
  if (best != null && models.value.model == model) {
    final account = accounts.all.value
        .where((account) => account.id == providerId)
        .firstOrNull;
    final free = freeAndPaidOf(account, best.ref, offered)?.free;
    await accounts.setDefault((free ?? best).ref);
  }
}

AgentSummary? usualOf(List<AgentSummary> agents) =>
    agents.where((agent) => agent.isDefault).firstOrNull ?? agents.firstOrNull;

/// The agent of this phone as the lists of the app know it: [saved], which they
/// may not show yet, or the usual one.
AgentSummary? agentOnPhone(Fleet fleet, [AgentProfile? saved]) {
  final machine = fleet.machines.value
      .where((machine) => machine.kind == MachineKind.phone)
      .firstOrNull;
  if (machine == null) return null;
  final agents = machine.agents.all.value;
  return agents.where((agent) => agent.id == saved?.id).firstOrNull ??
      usualOf(agents) ??
      (saved == null
          ? null
          : AgentSummary(
              machineId: machine.id,
              id: saved.id,
              name: saved.name,
              emoji: saved.emoji.isEmpty ? null : saved.emoji,
            ));
}
