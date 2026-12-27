import 'package:flutter/widgets.dart';

import '../../features/inbox/outside_cards.dart';
import '../needs_you.dart';
import 'ask_card.dart';
import 'lend_card.dart';

/// Something that waits for the user, ready to be answered.
class NeedCard extends StatelessWidget {
  const NeedCard(this.need, {this.index = 1, this.count = 1, super.key});

  final Need need;

  /// Of several that wait in the same place, which one this is, from 1.
  final int index;
  final int count;

  @override
  Widget build(BuildContext context) => switch (need) {
    AskNeed(:final ask) => AskCard(ask, index: index, count: count),
    LendingNeed(:final lending) => LendCard(
      lending,
      index: index,
      count: count,
    ),
    SignInNeed(:final request) => SignInCard(request),
    PairingNeed(:final request) => PairingCard(request),
    HelperNeed(:final helper) => HelperCard(helper),
    SenderNeed(:final request) => SenderCard(request),
  };
}
