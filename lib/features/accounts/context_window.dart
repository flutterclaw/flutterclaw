import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// How many tokens the models of a server of one's own can read at once, as the
/// user has said. Null when they have not.
int? contextWindowOf(PhoneSettings settings, String providerId) =>
    switch (settings[contextWindowPath(providerId)]) {
      final int tokens => tokens,
      _ => null,
    };

String contextWindowPath(String providerId) =>
    'providers.$providerId.context_window';

/// The sizes model programs offer.
const List<int> _sizes = [
  4 * _k,
  8 * _k,
  16 * _k,
  32 * _k,
  64 * _k,
  128 * _k,
  256 * _k,
  _k * _k,
];

const int _k = 1024;

extension on Words {
  /// "32K tokens" for 32,768, as the programs themselves say it.
  String contextSize(int tokens) {
    final round = switch (tokens) {
      _ when tokens % _k != 0 => tokens,
      _ when tokens % (_k * _k) == 0 => tokens ~/ (_k * _k) * 1000000,
      _ => tokens ~/ _k * 1000,
    };
    return measureTokens(tokens, shortNumber(round));
  }

  /// A page of a book has about 650 tokens.
  String contextPages(int tokens) =>
      accountsMemoryPages(number((tokens / 650).round()));
}

/// Lets the user say how much the models of their server can keep in mind.
/// Nobody else knows: such a server does not tell.
class ContextWindowSection extends ConsumerStatefulWidget {
  const ContextWindowSection({required this.providerId, super.key});

  final String providerId;

  @override
  ConsumerState<ContextWindowSection> createState() =>
      _ContextWindowSectionState();
}

class _ContextWindowSectionState extends ConsumerState<ContextWindowSection>
    with Acting {
  Future<void> _choose(PhoneSettings settings, int? now) async {
    final choice = await showFcSheet<({int? tokens})>(
      context,
      title: context.words.accountsMemory,
      builder: (context) => _Sizes(now: now),
    );
    if (choice == null || choice.tokens == now || !mounted) return;
    await act(
      () => settings.set(contextWindowPath(widget.providerId), choice.tokens),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final now = contextWindowOf(settings, widget.providerId);
    return FcSection(
      footer: words.accountsMemoryText,
      children: [
        FcRow(
          title: words.accountsMemory,
          subtitle: now == null
              ? words.accountsMemoryAuto
              : words.contextSize(now),
          busy: isBusy(),
          onTap: () => unawaited(_choose(settings, now)),
        ),
      ],
    );
  }
}

class _Sizes extends StatelessWidget {
  const _Sizes({required this.now});

  final int? now;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final sizes = {..._sizes, ?now}.toList()..sort();
    void choose(int? tokens) => Navigator.pop(context, (tokens: tokens));
    return ListView(
      shrinkWrap: true,
      children: [
        FcSection(
          footer: words.accountsMemoryHelp,
          children: [
            FcCheckRow.single(
              title: words.accountsMemoryAuto,
              subtitle: words.accountsMemoryAutoText,
              selected: now == null,
              onTap: () => choose(null),
            ),
            for (final size in sizes)
              FcCheckRow.single(
                title: words.contextSize(size),
                subtitle: words.contextPages(size),
                selected: size == now,
                onTap: () => choose(size),
              ),
          ],
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
