import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:fc_phone/fc_phone.dart' show PhoneNetwork, PhoneReadings;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart' show NoticePermission;
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/features/server/self_check.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart' show When;

import '../../support/app_harness.dart';
import '../this_phone/worlds.dart';

void main() {
  late TestApp app;
  late DateTime now;

  setUp(() {
    app = TestApp()..fillWithSamples();
    now = app.now;
    // One of the samples needs its owner.
    final channels = app.thisPhone.channels.all;
    channels.value = [
      for (final channel in channels.value)
        if (!channel.needsOwner) channel,
    ];
    app.thisPhone.connections.status.value = statusWith(app, networks: [wifi]);
    app.outside.service = ServiceRun(
      since: now.subtract(const Duration(hours: 9)),
      start: ServiceStart.phoneOn,
    );
    app.serverWatch.lastPulseAt = now.subtract(const Duration(minutes: 11));
    app.phone.state = const PhoneReadings(
      network: PhoneNetwork.wifi,
      storageFree: 9 << 30,
    );
  });

  SelfCheck check() => SelfCheck(
    phone: app.thisPhone,
    outside: app.outside,
    notices: app.notices,
    server: app.serverWatch,
    readings: app.phone,
    now: () => now,
    isAndroid: app.facts.isAndroid,
  );

  Future<Finding> look(CheckLine line) => check().look(line);

  /// What is found, and what mends it.
  Future<void> expects(CheckLine line, WhatIsFound what, [Fix? fix]) async {
    final finding = await look(line);
    expect((finding.what, finding.fix), (what, fix));
    expect(finding.mark == CheckMark.good, fix == null);
  }

  test('a good server has nothing to mend', () async {
    for (final line in check().lines) {
      final finding = await look(line);
      expect(finding.mark, CheckMark.good, reason: line.name);
      expect(finding.fix, isNull, reason: line.name);
    }
    expect(app.serverWatch.asked.single.host, wifi.address.address);
  });

  test('says what is wrong with a messenger, and what to do', () async {
    app.thisPhone.channels.all.value = [
      const ChannelView(
        id: 'whatsapp',
        name: 'WhatsApp',
        isConfigured: true,
        isEnabled: true,
        state: 'needs_attention',
        fault: ChannelFault.linkEnded,
      ),
    ];
    final finding = await look(CheckLine.messengers);
    expect((finding.fix, finding.about), (Fix.messenger, 'whatsapp'));
    expect(
      finding.textIn(shownWords, When(shownWords, now, is24Hours: true)),
      shownWords.channelsFaultLinkEnded('WhatsApp'),
    );
  });

  test('says that the credit is gone, and not that the key is wrong', () async {
    final accounts = app.thisPhone.accounts.all;
    accounts.value = [
      ProviderView(
        id: 'openai',
        name: 'OpenAI',
        baseUrl: Uri.parse('https://api.openai.com/v1'),
        auth: const {ProviderAuth.apiKey},
        isConfigured: true,
        problem: const LlmException(LlmFailure.billing, 'No credit.'),
      ),
    ];
    final finding = await look(CheckLine.account);
    expect(
      (finding.what, finding.fix),
      (WhatIsFound.accountRefused, Fix.account),
    );
    expect(
      finding.textIn(shownWords, When(shownWords, now, is24Hours: true)),
      shownWords.accountsCreditTitle('OpenAI'),
    );
  });

  test('every problem has its way out', () async {
    final channels = app.thisPhone.channels;
    app.outside.service = null;
    await expects(CheckLine.running, WhatIsFound.runsNot, Fix.start);
    app.thisPhone.settings['energy.mode'] = 'charging';
    // On the charger it should run as well.
    await expects(CheckLine.running, WhatIsFound.runsNot, Fix.start);
    app.serverWatch.now(isCharging: false);
    await expects(CheckLine.running, WhatIsFound.waitsForCharger);
    app.thisPhone.settings['energy.mode'] = 'open';
    await expects(CheckLine.running, WhatIsFound.turnedOff, Fix.turnOn);
    expect(check().lines, isNot(contains(CheckLine.pulse)));

    app.outside.isFree = false;
    await expects(CheckLine.battery, WhatIsFound.heldBack, Fix.battery);
    app.notices.permission.value = NoticePermission.denied;
    await expects(CheckLine.notices, WhatIsFound.noticesOff, Fix.notices);

    app.serverWatch.answers = false;
    await expects(CheckLine.gateway, WhatIsFound.gatewayDead, Fix.connections);
    blockPort(app);
    await expects(CheckLine.gateway, WhatIsFound.portTaken, Fix.connections);

    channels.put(_signal('reconnecting'));
    await expects(
      CheckLine.messengers,
      WhatIsFound.messengerLost,
      Fix.messenger,
    );
    channels.put(_signal('needs_attention'));
    await expects(
      CheckLine.messengers,
      WhatIsFound.messengerBroken,
      Fix.messenger,
    );
    channels.all.value = const [];
    await expects(
      CheckLine.messengers,
      WhatIsFound.noMessenger,
      Fix.messengers,
    );

    app.phone.state = const PhoneReadings(
      network: PhoneNetwork.wifi,
      storageFree: 200 << 20,
    );
    await expects(CheckLine.space, WhatIsFound.spaceLow, Fix.space);
    app.thisPhone.accounts.all.value = const [];
    await expects(CheckLine.account, WhatIsFound.noAccount, Fix.addAccount);
  });

  test('interruptions that mended themselves are counted', () async {
    app.serverWatch.gaps['telegram'] = [(from: now, to: now)];
    final finding = await look(CheckLine.messengers);
    expect(finding.mark, CheckMark.good);
    expect(finding.count, 1);
  });

  group('the wake-ups of Android', () {
    test('may still be to come', () async {
      app.serverWatch.lastPulseAt = null;
      app.outside.service = ServiceRun(
        since: now.subtract(const Duration(minutes: 3)),
        start: ServiceStart.app,
      );
      await expects(CheckLine.pulse, WhatIsFound.pulseYoung);
    });

    test('are late', () async {
      app.serverWatch.lastPulseAt = now.subtract(const Duration(hours: 3));
      await expects(CheckLine.pulse, WhatIsFound.pulseLate, Fix.systemSettings);
    });

    test('never came', () async {
      app.serverWatch.lastPulseAt = null;
      await expects(
        CheckLine.pulse,
        WhatIsFound.pulseNever,
        Fix.systemSettings,
      );
    });
  });

  test('an iPhone is asked nothing about Android', () async {
    app = TestApp(isAndroid: false)..fillWithSamples();
    expect(
      check().lines,
      isNot(anyOf(contains(CheckLine.battery), contains(CheckLine.pulse))),
    );
    app.thisPhone.settings['energy.mode'] = 'open';
    await expects(CheckLine.running, WhatIsFound.turnedOff, Fix.turnOn);
  });

  testWidgets('what was mended is looked at again', (tester) async {
    app.outside.isFree = false;
    await app.pump(
      tester,
      at: const Place(
        destination: Destination.server,
        trails: {
          Destination.server: [ServerTestSpot()],
        },
      ),
    );
    expect(find.text(shownWords.serverTestProblems(1)), findsOneWidget);
    await tester.tap(find.text(shownWords.serverCheckBattery));
    await tester.pumpAndSettle();
    expect(app.outside.calls, ['background']);
    app.outside.isFree = true;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(shownWords.serverTestFine), findsOneWidget);
  });
}

ChannelView _signal(String state) => ChannelView(
  id: 'signal',
  name: 'Signal',
  isConfigured: true,
  isEnabled: true,
  state: state,
);
