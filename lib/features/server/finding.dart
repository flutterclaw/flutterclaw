import 'package:flutter/foundation.dart' show immutable;

import '../../local/this_phone.dart' show ChannelView, ProviderView;
import '../../words/words.dart';
import '../accounts/account_facts.dart';
import '../accounts/health_words.dart';
import '../channels/channel_refusal.dart';

/// What the test looks at.
enum CheckLine {
  running,
  account,
  messengers,
  gateway,
  battery,
  notices,
  pulse,
  space;

  String nameIn(Words words) => switch (this) {
    running => words.serverCheckRunning,
    account => words.serverCheckAccount,
    messengers => words.serverCheckMessengers,
    gateway => words.serverCheckGateway,
    battery => words.serverCheckBattery,
    notices => words.serverCheckNotices,
    pulse => words.serverCheckPulse,
    space => words.serverCheckSpace,
  };
}

enum CheckMark {
  good,

  /// Nothing is broken, but others will notice, or it could be better.
  note,
  bad,
}

/// Where a problem is mended.
enum Fix {
  turnOn,
  start,
  serverMode,
  systemSettings,
  addAccount,
  account,
  messengers,
  messenger,
  connections,
  battery,
  notices,
  space,
}

enum WhatIsFound {
  runsWhileOpen,
  turnedOff,
  runsSince,
  waitsForCharger,
  runsNot,
  noAccount,
  accountsAnswer,
  accountRefused,
  accountAway,
  noMessenger,
  messengersConnected,
  messengerLost,
  messengerBroken,
  gatewayOff,
  gatewayAlone,
  gatewayHere,
  gatewayAnswers,
  gatewayDead,
  portTaken,
  leftAlone,
  heldBack,
  noticesOn,
  noticesOff,
  pulseYoung,
  pulseOnTime,
  pulseLate,
  pulseNever,
  spaceFine,
  spaceLow,
  spaceFull,
  spaceUnknown,
}

/// The answer of one [CheckLine].
@immutable
final class Finding {
  const Finding.good(
    this.what, {
    this.names = const [],
    this.count = 0,
    this.at,
  }) : mark = CheckMark.good,
       fix = null,
       about = null,
       messenger = null,
       account = null;

  const Finding.note(
    this.what, {
    required Fix this.fix,
    this.names = const [],
    this.count = 0,
    this.at,
    this.about,
  }) : mark = CheckMark.note,
       messenger = null,
       account = null;

  const Finding.bad(
    this.what, {
    required Fix this.fix,
    this.names = const [],
    this.count = 0,
    this.at,
    this.about,
    this.messenger,
    this.account,
  }) : mark = CheckMark.bad;

  final CheckMark mark;
  final WhatIsFound what;

  /// Companies, messengers or an address.
  final List<String> names;

  /// Bytes, a port or how often.
  final int count;
  final DateTime? at;

  /// Null when there is nothing to mend.
  final Fix? fix;

  /// The id of what has to be mended.
  final String? about;

  /// The one that needs its owner, which knows why.
  final ChannelView? messenger;

  /// The one that is turned down, which knows why too.
  final ProviderView? account;

  String textIn(Words words, When when) {
    String time() => when.within.full(at!);
    return switch (what) {
      WhatIsFound.runsWhileOpen => words.serverRunApple,
      WhatIsFound.turnedOff => words.serverRunOff,
      WhatIsFound.runsSince => words.serverRunSince(time()),
      WhatIsFound.waitsForCharger => words.serverRunCharger,
      WhatIsFound.runsNot => words.serverRunNot,
      WhatIsFound.noAccount => words.serverAccountNone,
      WhatIsFound.accountsAnswer => words.serverAccountFine(words.row(names)),
      WhatIsFound.accountRefused => switch (account) {
        final account? when healthOf(account).needsUser =>
          words.accountProblem(account, healthOf(account)).$1,
        _ => words.serverAccountRefused(names.first),
      },
      WhatIsFound.accountAway => words.serverAccountGone(names.first),
      WhatIsFound.noMessenger => words.serverLinksNone,
      WhatIsFound.messengersConnected when count > 0 => words.serverLinksGaps(
        words.row(names),
        count,
      ),
      WhatIsFound.messengersConnected => words.serverLinksFine(
        words.row(names),
      ),
      WhatIsFound.messengerLost => words.serverLinksLost(names.first),
      WhatIsFound.messengerBroken => words.channelAttention(messenger!),
      WhatIsFound.gatewayOff => words.serverGatewayOff,
      WhatIsFound.gatewayAlone => words.serverGatewayAlone,
      WhatIsFound.gatewayHere => words.serverGatewayHere,
      WhatIsFound.gatewayAnswers => words.serverGatewayFine(names.first),
      WhatIsFound.gatewayDead => words.serverGatewayDead(names.first),
      WhatIsFound.portTaken => words.serverGatewayPort(count),
      WhatIsFound.leftAlone => words.serverBatteryFree,
      WhatIsFound.heldBack => words.serverBatteryHeldWhy,
      WhatIsFound.noticesOn => words.serverNoticesFine,
      WhatIsFound.noticesOff => words.serverNoticesOff,
      WhatIsFound.pulseYoung => words.serverPulseYoung,
      WhatIsFound.pulseOnTime => words.serverPulseFine(time()),
      WhatIsFound.pulseLate => words.serverPulseLate(time()),
      WhatIsFound.pulseNever => words.serverPulseNever(time()),
      WhatIsFound.spaceFine => words.serverSpaceFine(words.bytes(count)),
      WhatIsFound.spaceLow => words.serverSpaceLow(words.bytes(count)),
      WhatIsFound.spaceFull => words.serverSpaceFull,
      WhatIsFound.spaceUnknown => words.serverSpaceUnknown,
    };
  }
}
