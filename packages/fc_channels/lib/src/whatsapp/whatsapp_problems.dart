import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../adapter/channel_adapter.dart';
import '../shared/send_trouble.dart';

/// Nothing is linked, or not what the settings say.
const ChannelProblem notLinked = ChannelProblem.needsOwner(
  'This phone is not linked to WhatsApp any more. Link it again.',
  fault: ChannelFault.linkEnded,
);

/// Another connection took the place of this one, which may be over by itself:
/// the one from before a crash, or the phone that the user has just left.
const ChannelProblem usedByAnother = ChannelProblem.passing(
  'Another connection used the same link to WhatsApp.',
  fault: ChannelFault.usedElsewhere,
  retryAfter: Duration(minutes: 5),
);

/// Why the connection or an attempt to link ended.
ChannelProblem problemOf(WaClosed closed) => switch (closed.end) {
  WaEnd.signedOut => notLinked,
  WaEnd.blocked => const ChannelProblem.needsOwner(
    'WhatsApp has blocked this number. Open WhatsApp to see what it says.',
    fault: ChannelFault.accountBlocked,
  ),
  WaEnd.outdated => const ChannelProblem.needsOwner(
    'WhatsApp does not accept this version of FlutterClaw any more. Update '
    'the app.',
    fault: ChannelFault.appOutdated,
  ),
  WaEnd.replaced => const ChannelProblem.needsOwner(
    'Another program uses the same link to WhatsApp.',
    fault: ChannelFault.usedElsewhere,
  ),
  WaEnd.linkExpired => const ChannelProblem.needsOwner(
    'WhatsApp did not confirm the link in time. Try again with a new code.',
    fault: ChannelFault.linkExpired,
  ),
  WaEnd.notWhatsApp => ChannelProblem.passing(
    'Something between this phone and WhatsApp answers in its place.',
    fault: ChannelFault.addressWrong,
    retryAfter: closed.retryAfter ?? const Duration(minutes: 15),
  ),
  WaEnd.slowDown => ChannelProblem.passing(
    'WhatsApp asks to wait before the next attempt.',
    fault: ChannelFault.rateLimited,
    retryAfter: closed.retryAfter ?? const Duration(minutes: 5),
  ),
  WaEnd.lost || WaEnd.restart => ChannelProblem.passing(
    'The connection to WhatsApp was lost.',
    fault: ChannelFault.unreachable,
    retryAfter: closed.retryAfter,
  ),
};

/// What the owner should know about although the attempts go on: some networks
/// put themselves in the place of every server, and another one may not.
ChannelProblem? limitationOf(WaClosed closed) => closed.end == WaEnd.notWhatsApp
    ? const ChannelProblem.needsOwner(
        'Something between this phone and WhatsApp answers in its place. Try '
        'another network.',
        fault: ChannelFault.addressWrong,
      )
    : null;

/// What became of a message that did not go out.
SendOutcome outcomeOf(WaNotSent problem, String Function(SendTrouble) why) =>
    switch (problem.why) {
      WaRefusal.offline => SendDeferred(why(SendTrouble.unreachable)),
      WaRefusal.unknown => SendUncertain(why(SendTrouble.unconfirmed)),
      WaRefusal.noRecipient => SendRefused(why(SendTrouble.notOnWhatsApp)),
      WaRefusal.notAllowed => SendRefused(why(SendTrouble.mustWriteFirst)),
      WaRefusal.tooMany => SendDeferred(
        why(SendTrouble.mustWait),
        retryAfter: const Duration(minutes: 5),
      ),
      WaRefusal.upload => SendDeferred(why(SendTrouble.uploadFailed)),
      WaRefusal.refused => SendRefused(why(SendTrouble.refused)),
    };
