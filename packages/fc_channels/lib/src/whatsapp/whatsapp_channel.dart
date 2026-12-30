import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_linking.dart';
import 'whatsapp_adapter.dart';
import 'whatsapp_ids.dart';
import 'whatsapp_problems.dart';

/// Opens what is stored about the linked account. May throw a [ChannelProblem],
/// such as while the phone is locked.
typedef WhatsAppOpener = Future<WhatsAppClient> Function();

/// WhatsApp, as a linked device like WhatsApp Web.
final class WhatsAppChannel implements LinkedChannelKind, NamesChats {
  /// Without an opener this only describes the channel, for forms.
  WhatsAppChannel([this._opener]);

  final WhatsAppOpener? _opener;
  Future<WhatsAppClient>? _client;

  /// The client that everything here shares: a second one for the same account
  /// would use its keys twice.
  Future<WhatsAppClient> _open() {
    if (_client case final client?) return client;
    final opener = _opener;
    if (opener == null) throw StateError('WhatsApp is only described here');
    final opening = _client = opener();
    // The phone may be unlocked at the next attempt.
    opening.then<void>((_) {}, onError: (_) => _client = null).ignore();
    return opening;
  }

  @override
  String get id => 'whatsapp';

  @override
  String get name => 'WhatsApp';

  // Editing a message for every second of an answer is what no person does.
  @override
  ChannelTraits get traits => const ChannelTraits(
    typingInterval: Duration(seconds: 10),
    canSync: true,
    needsOpus: true,
    changes: {...MessageAct.values},
    listsGroups: true,
  );

  @override
  List<ChannelField> get fields => const [
    ChannelField(
      key: LinkedChannelKind.accountKey,
      label: 'Linked number',
      help: 'Written when this phone is linked to WhatsApp.',
      example: '34600000000',
    ),
    ChannelField(
      key: 'mode',
      label: 'Whose number it is',
      help:
          'self: your own number; the agent answers in your chat with '
          'yourself, and the people and groups you add. number: a number for '
          'the agent, to which people write.',
      isRequired: false,
      example: 'self',
    ),
    ChannelField.toggle(
      key: 'read_receipts',
      label: 'Tell people that their message was read',
      help: 'Only for messages the agent answers.',
    ),
    ChannelField.toggle(
      key: 'sign_answers',
      label: 'Put the name of the agent above its answers',
      help:
          'With your own number, where the agent writes with your name. On '
          'unless you turn it off.',
      isOnAtFirst: true,
    ),
  ];

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    // Asking the server would need the one connection that there can be.
    final account = (await _open()).account;
    if (account == null || account.number != setup.field('account')) {
      throw notLinked;
    }
    return ChannelAccount(id: account.number, name: '+${account.number}');
  }

  @override
  ChannelAdapter open(ChannelSetup setup) => WhatsAppAdapter(
    setup: setup,
    mode: WhatsAppMode.of(setup.settings['mode']),
    open: _open,
  );

  // Not a generator, which would notice only at the next step that nobody
  // listens any more.
  @override
  Stream<ChannelLinkStep> link(LinkRequest request, ChannelSetup setup) =>
      Stream.fromFuture(_readyToLink(request)).asyncExpand(
        (ready) => ready.$1
            .link(ready.$2)
            .map(_stepOf)
            .handleError(
              (Object error) => throw problemOf(error as WaClosed),
              test: (error) => error is WaClosed,
            ),
      );

  Future<(WhatsAppClient, WaLinkWay)> _readyToLink(LinkRequest request) async {
    final way = switch (request) {
      LinkByCode(:final number) => WaLinkByCode(_digitsOf(number)),
      LinkByQr() => const WaLinkByQr(),
    };
    return (await _open(), way);
  }

  static ChannelLinkStep _stepOf(WaLinkStep step) => switch (step) {
    WaShowCode(:final code) => ShowLinkCode(code),
    WaShowQr(:final text, :final until) => ShowLinkQr(text, until),
    WaLinking() => const LinkConfirming(),
    WaLinked(:final account) => ChannelLinked(
      accountId: account.number,
      accountName: '+${account.number}',
    ),
  };

  static String _digitsOf(String number) {
    final digits = number.replaceAll(RegExp('[^0-9]'), '');
    // The longest number there is has 15 digits, with the country code.
    if (digits.length < 7 || digits.length > 15 || digits.startsWith('0')) {
      throw const ChannelProblem.needsOwner(
        'Enter the number with its country code, such as +34 600 000 000.',
        fault: ChannelFault.malformed,
        details: ['number'],
      );
    }
    return digits;
  }

  @override
  JsonMap settingsAfterLink(
    ChannelLinked linked, {
    required JsonMap before,
    required JsonMap wanted,
  }) {
    final mode = WhatsAppMode.of(wanted['mode'] ?? before['mode']);
    final isSameAccount =
        '${before[LinkedChannelKind.accountKey] ?? linked.accountId}' ==
        linked.accountId;
    final keepsRules =
        isSameAccount &&
        before['owners'] != null &&
        before['mode'] == mode.name;
    return {
      LinkedChannelKind.accountKey: linked.accountId,
      'mode': mode.name,
      'read_receipts': before['read_receipts'] ?? true,
      'sign_answers': before['sign_answers'] ?? true,
      if (!keepsRules) ...{
        // Nobody has to say who the owner is: whoever wrote to themselves from
        // the linked account holds that phone in their hand.
        'owners': [
          if (isSameAccount && before['owners'] is List)
            for (final id in before['owners']! as List<Object?>)
              if (id != OwnIds.sender &&
                  id != WaChatId.ofNumber(linked.accountId).value)
                id,
          OwnIds.sender,
          WaChatId.ofNumber(linked.accountId).value,
        ],
        'dm_policy': switch (mode) {
          WhatsAppMode.self => 'allowlist',
          WhatsAppMode.number => 'ask',
        },
        if (!isSameAccount) ...{'allow_from': null, 'groups': null},
      },
    };
  }

  @override
  String? ownersIdIn(JsonMap settings) =>
      WhatsAppMode.of(settings['mode']) == WhatsAppMode.self
      ? OwnIds.sender
      : null;

  @override
  Set<String> ownIdsIn(JsonMap settings) => {
    OwnIds.sender,
    if (settings[LinkedChannelKind.accountKey] case final account?)
      WaChatId.ofNumber('$account').value,
  };

  @override
  ({String id, String name})? chatMeant(String text) {
    final chat = chatIdOf(text);
    if (chat == null) return null;
    final number = chat.number;
    return (id: chat.value, name: number == null ? chat.value : '+$number');
  }

  @override
  Future<void> unlink(ChannelSetup setup, CancelToken cancel) async {
    final client = await _open();
    final limited = cancel.child();
    final timer = Timer(
      const Duration(seconds: 5),
      () => limited.cancel('no answer'),
    );
    try {
      await client.unlink(limited);
    } on CancelledException {
      // The keys are gone, and WhatsApp drops a device that never comes back.
    } on WaClosed {
      // The same.
    } finally {
      timer.cancel();
      limited.dispose();
    }
  }

  @override
  Future<void> close() async {
    final opening = _client;
    if (opening == null) return;
    _client = null;
    try {
      await (await opening).close();
    } on ChannelProblem {
      // It never opened.
    }
  }
}
