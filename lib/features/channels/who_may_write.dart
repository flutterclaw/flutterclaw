import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/owner.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_desk.dart';
import 'channel_logic.dart';

/// What happens when somebody writes who is not on the list.
class WhoMayWrite extends ConsumerWidget {
  const WhoMayWrite({
    required this.access,
    required this.isOwnNumber,
    required this.onChange,
    super.key,
  });

  final Access access;

  /// Whether people write to the number that the user has themselves. Then every
  /// one of these choices is felt by everybody they know.
  final bool isOwnNumber;
  final ValueChanged<AccessChange> onChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return FcSection(
      header: words.channelsWho,
      footer: _footer(words),
      children: [
        for (final (policy, title, text) in [
          (
            'allowlist',
            words.channelsPolicyList,
            isOwnNumber
                ? words.channelsPolicyListOwn
                : words.channelsPolicyListText,
          ),
          (
            'ask',
            words.channelsPolicyAsk,
            isOwnNumber
                ? words.channelsPolicyAskOwn
                : words.channelsPolicyAskText,
          ),
          ('open', words.channelsPolicyOpen, words.channelsPolicyOpenText),
          (
            'off',
            words.channelsPolicyOff,
            isOwnNumber
                ? words.channelsPolicyOffOwn
                : words.channelsPolicyOffText,
          ),
        ])
          FcCheckRow.single(
            title: title,
            subtitle: text,
            selected: access.policy == policy,
            onTap: () => unawaited(_choose(context, ref, policy)),
          ),
      ],
    );
  }

  String? _footer(Words words) => switch (access.policy) {
    'open' => _warning(words),
    _ when isOwnNumber && access.isClosed => words.channelsNobodyOwn,
    // The person who has the number is no owner of the bot by that.
    _ when !isOwnNumber && access.isClosed => words.channelsNobody,
    _ => null,
  };

  static String _warning(Words words) => words.channelsPolicyOpenWarning(
    StrangerBrake.mostInAnHour,
    StrangerBrake.silence.inHours,
  );

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    String policy,
  ) async {
    if (policy == access.policy) return;
    if (policy == 'open') {
      final words = context.words;
      final isSure = await showFcConfirm(
        context,
        title: words.channelsPolicyOpenTitle,
        message: _warning(words),
        confirm: words.channelsPolicyOpenNow,
      );
      if (!isSure || !context.mounted) return;
      if (!await isOwner(context, ref, reason: words.appOwnerAccess)) return;
    }
    onChange((_) => {'dm_policy': policy});
  }
}
