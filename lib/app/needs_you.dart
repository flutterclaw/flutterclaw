import 'dart:async';

import 'package:fc_client/fc_client.dart' show Ask, Live, LiveValue;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../local/this_phone.dart';
import 'services/app_services.dart';
import 'services/lending_desk.dart';

/// Something that waits for an answer of the user.
sealed class Need {
  const Need({required this.id, this.since});

  final String id;
  final DateTime? since;
}

/// An agent asks for permission, or has a question.
final class AskNeed extends Need {
  // Two machines can use the same id for different requests.
  AskNeed(this.ask)
    : super(id: 'ask ${ask.chat.machineId} ${ask.id}', since: ask.askedAt);

  final Ask ask;
}

/// An agent on another machine wants to use something of this phone.
final class LendingNeed extends Need {
  LendingNeed(this.lending) : super(id: lending.id, since: lending.askedAt);

  final OpenLending lending;
}

/// Somebody signs in to this phone from a browser.
final class SignInNeed extends Need {
  SignInNeed(this.request)
    : super(id: 'sign-in ${request.id}', since: request.createdAt);

  final SignInRequest request;
}

/// An OpenClaw app wants to use the agents of this phone.
final class PairingNeed extends Need {
  PairingNeed(this.request)
    : super(id: 'pairing ${request.id}', since: request.createdAt);

  final PairingRequest request;
}

/// Another device offers its abilities to the agents of this phone.
final class HelperNeed extends Need {
  // It can offer something else while the user reads. That is another request.
  HelperNeed(this.helper)
    : super(id: 'helper ${helper.nodeId} ${helper.pendingRequestId}');

  final NodeSummary helper;
}

/// Somebody wrote to an agent of this phone for the first time.
final class SenderNeed extends Need {
  SenderNeed(this.request)
    : super(id: 'sender ${request.id}', since: request.createdAt);

  final SenderRequest request;
}

/// Everything that waits for the user, from all machines and from this phone,
/// oldest first. The badge of the inbox and that of the app icon count it.
final needsProvider = Provider<Live<List<Need>>>((ref) {
  final fleet = ref.watch(fleetProvider);
  final phone = ref.watch(thisPhoneProvider);
  final lending = ref.watch(lendingProvider);
  final connections = phone.connections;

  List<Need> collect() {
    final needs = <Need>[
      for (final ask in fleet.asks.value) AskNeed(ask),
      for (final request in lending.requests.value) LendingNeed(request),
      for (final request in connections.signIns.value) SignInNeed(request),
      for (final request in connections.pairings.value) PairingNeed(request),
      for (final helper in connections.helpers.value)
        if (helper.isWaiting) HelperNeed(helper),
      for (final request in phone.channels.requests.value) SenderNeed(request),
    ];
    final last = DateTime.utc(9999);
    return needs..sort((a, b) => (a.since ?? last).compareTo(b.since ?? last));
  }

  final all = LiveValue(collect());
  final sources = <Live<Object?>>[
    fleet.asks,
    lending.requests,
    connections.signIns,
    connections.pairings,
    connections.helpers,
    phone.channels.requests,
  ];
  final subscriptions = [
    for (final source in sources)
      source.changes.listen((_) => all.value = collect()),
  ];
  ref.onDispose(() {
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    all.close();
  });
  return all;
});
