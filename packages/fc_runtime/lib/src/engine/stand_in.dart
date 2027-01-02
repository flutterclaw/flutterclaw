import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/event.dart';
import '../api/principal.dart';
import '../services/models/chosen_models.dart';
import 'small_window.dart';
import 'tokens.dart';
import 'turn.dart';

/// At this charge and below, without a charger, a cheaper model answers when
/// nobody waits in front of the phone.
const int almostEmptyBattery = 10;

/// How long a server in the user's own network has to say what it can do.
const Duration _reachLimit = Duration(seconds: 5);

/// Puts another model before those of [turn] when the phone has no network or
/// almost no battery. The usual ones stay behind it, so they answer when it
/// does not. Null when there is nothing to wait for.
Future<void>? chooseStandIn(Turn turn) {
  final usual = turn.models.firstOrNull;
  // A call has its own model.
  if (usual == null || turn.exchange != null) return null;
  if (_decided(turn)?.isEmpty ?? false) return null;
  if (turn.kernel.host.status.isOnline) {
    _use(turn, _cheaper(turn, usual), StandInReason.battery);
    return null;
  }
  return _atHome(
    turn,
    usual,
  ).then((ref) => _use(turn, ref, StandInReason.offline));
}

void _use(Turn turn, ModelRef? ref, StandInReason reason) {
  if (ref == null) return;
  turn
    ..models.remove(ref)
    ..models.insert(0, ref)
    ..standIn = (model: ref, reason: reason);
}

/// What the user lets take over, null while they have not decided.
List<ModelRef>? _decided(Turn turn) =>
    turn.agent.fallbacks ?? turn.kernel.models.defaultFallbacks;

/// A model on a server of the user's own that answers now. One that the user
/// has chosen somewhere comes first.
Future<ModelRef?> _atHome(Turn turn, ModelRef usual) async {
  final models = turn.kernel.models;
  final servers = [
    for (final view in models.providers)
      if (view.isLocal && view.isConfigured) view.id,
  ];
  if (servers.contains(usual.provider)) return null;
  final files = _filesOf(turn);
  final said = estimateRows(turn.kernel.store.messages.history(turn.sessionId));
  // A long conversation would be summarized for a small window, and the usual
  // model would find the summary in its place.
  bool fits(ModelInfo info) =>
      info.supportsTools &&
      files.every(info.reads) &&
      (!isSmallWindow(info.contextWindow) ||
          hasRoomFor(said, info.contextWindow));
  final chosen = {...turn.models, ...chosenModels(turn.kernel)};
  for (final id in servers) {
    final List<ModelInfo> offered;
    try {
      // Asked anew, which also says whether it can be reached from here.
      offered = await turn.cancel.race(
        models.modelsOf(id, refresh: true).timeout(_reachLimit),
      );
    } on CancelledException {
      rethrow;
    } on Exception {
      continue;
    }
    final able = offered.where(fits);
    final best =
        able.where((info) => chosen.contains(info.ref)).firstOrNull ??
        able.firstOrNull;
    if (best != null) return best.ref;
  }
  return null;
}

/// The cheapest model that can do what [usual] can, among those the user has
/// chosen somewhere and those we recommend of the companies that read this
/// conversation anyway. Null when none is cheaper. One that trains on chats is
/// no way to save, also where the user has agreed to it for something else.
ModelRef? _cheaper(Turn turn, ModelRef usual) {
  final kernel = turn.kernel;
  final status = kernel.host.status;
  final percent = status.batteryPercent;
  if (percent == null ||
      percent > almostEmptyBattery ||
      (status.isCharging ?? true) ||
      _isWaitedFor(turn) ||
      !kernel.setting('energy.cheaper_model', true)) {
    return null;
  }
  final now = kernel.models.info(usual);
  final price = _priceOf(now);
  if (price == null) return null;
  final connected = {
    for (final view in kernel.models.providers)
      if (view.isConfigured && view.problem == null) view.id,
  };
  // Without the accounts that would only take over by themselves: to spare the
  // battery is no reason to show a conversation to another company.
  final own = [usual, ...?_decided(turn)];
  final candidates = {
    ...own,
    ...chosenModels(kernel),
    for (final provider in {for (final ref in own) ref.provider})
      for (final name in recommendedModels[provider] ?? const <String>[])
        if (!status.isInMainlandChina ||
            !isModelNotOfferedInChina(name) ||
            isModelNotOfferedInChina(usual.model))
          ModelRef(provider, name),
  };
  final files = _filesOf(turn);
  final used = kernel.store.sessions.require(turn.sessionId).contextTokens;
  ModelRef? best;
  var least = price;
  for (final ref in candidates) {
    if (!connected.contains(ref.provider)) continue;
    final info = kernel.models.info(ref);
    final cost = _priceOf(info);
    if (cost == null || cost >= least) continue;
    if (info.trainsOnChats) continue;
    final canDoIt =
        (info.supportsTools || !now.supportsTools) &&
        // Its tools can hand it pictures later in the turn.
        (info.supportsImages || !now.supportsImages) &&
        files.every((file) => info.reads(file) || !now.reads(file)) &&
        // With room for the answers of its tools.
        (info.contextWindow >= now.contextWindow ||
            info.contextWindow > used * 2);
    if (!canDoIt) continue;
    best = ref;
    least = cost;
  }
  return best;
}

/// What an agent reads and writes: it reads far more. Null when nothing is
/// known for sure.
double? _priceOf(ModelInfo info) => switch (info) {
  ModelInfo(isEstimate: false, :final price?) => 4 * price.input + price.output,
  _ => null,
};

List<MediaPart> _filesOf(Turn turn) =>
    turn.kernel.store.messages
        .find(turn.sessionId, turn.userMessageId)
        ?.media ??
    const [];

/// Whether somebody looks at this phone and waits for the answer.
bool _isWaitedFor(Turn turn) {
  final by = turn.by.surface == Surface.subagent
      ? turn.parentPrincipal ?? turn.by
      : turn.by;
  return by.surface == Surface.app;
}
