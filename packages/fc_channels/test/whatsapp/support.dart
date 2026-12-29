import 'dart:async';
import 'dart:typed_data';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/access_policy.dart';
import 'package:fc_channels/src/core/channel_rules.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../discord/support.dart' show RecordingLink;

export '../discord/support.dart' show RecordingLink;

const ownNumber = '34600000000';
const ownId = '$ownNumber@s.whatsapp.net';
const ownLid = '111111111111111@lid';
const anaNumber = '34611111111';
const anaId = '$anaNumber@s.whatsapp.net';
const anaLid = '222222222222222@lid';
const familyId = '120363000000000001@g.us';

/// [people] says at any time what the owner has decided about who may write, as
/// `ChannelRules` reads it.
ChannelSetup setupOf(
  JsonMap settings, {
  Clock clock = const SystemClock(),
  String agentName = 'Claw',
  JsonMap Function()? people,
}) {
  final http = ServiceClient();
  addTearDown(http.close);
  return ChannelSetup(
    settings: {'account': ownNumber, ...settings},
    secrets: const {},
    http: http,
    clock: clock,
    agentName: () => agentName,
    standingOf: (chat, sender) => standingOf(
      chat,
      sender,
      ChannelRules.of({
        'enabled': true,
        ...settings,
        ...?people?.call(),
      }, ownersId: WhatsAppChannel().ownersIdIn(settings)),
    ),
  );
}

/// An adapter that is connected to a fake account.
final class Connected {
  Connected._(this.client, this.link, this.adapter, this._cancel, this.run);

  static Future<Connected> open(
    JsonMap settings, {
    FakeWhatsApp? client,
    Clock clock = const SystemClock(),
    JsonMap Function()? people,
  }) async {
    final whatsApp = client ?? FakeWhatsApp(account: FakeWhatsApp.sample);
    final link = RecordingLink();
    final adapter = WhatsAppChannel(() async => whatsApp)
        .open(setupOf(settings, clock: clock, people: people));
    final cancel = CancelToken();
    final run = adapter.run(link, cancel);
    run.ignore();
    addTearDown(() async {
      cancel.cancel();
      await run.catchError((Object _) {});
    });
    await link.onConnected;
    return Connected._(whatsApp, link, adapter, cancel, run);
  }

  final FakeWhatsApp client;
  final RecordingLink link;
  final ChannelAdapter adapter;
  final CancelToken _cancel;

  /// Ends when the adapter stops running.
  final Future<void> run;

  void stop() => _cancel.cancel();

  Future<SendOutcome> send(
    String text, {
    String to = anaId,
    String? replyTo,
    List<MediaPart> media = const [],
    bool isApproved = false,
  }) => adapter.send(
    OutgoingMessage(
      target: target(to, replyTo: replyTo),
      text: text,
      media: media,
      isApproved: isApproved,
    ),
    cancel: CancelToken.never,
  );

  /// The only message that went out.
  WaOutgoing get sent => client.sent.single.message;
}

DeliveryTarget target(String chat, {String? replyTo}) =>
    DeliveryTarget(channel: 'whatsapp', chatId: chat, replyTo: replyTo);

WaFile fileOf(
  WaFileKind kind, {
  String mimeType = 'image/jpeg',
  String path = '/file',
  String? name,
  int? bytes,
}) => WaFile(
  kind: kind,
  mimeType: mimeType,
  key: Uint8List(32),
  path: path,
  hash: Uint8List(32),
  encryptedHash: Uint8List(32),
  name: name,
  bytes: bytes,
);
