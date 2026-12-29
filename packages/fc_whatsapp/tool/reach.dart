// Asks the real WhatsApp whether it still speaks our protocol:
//
//   dart run tool/reach.dart
//
// It connects as a device that nobody has linked, with keys that are thrown away,
// waits for the first picture that a phone could scan, and leaves. No account is
// needed and none is touched. It prints the outline of what the server says, and
// neither keys nor the picture. Run it seldom: WhatsApp counts such attempts.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/connection/newest_revision.dart';
import 'package:fc_whatsapp/src/connection/sign_in.dart';
import 'package:fc_whatsapp/src/connection/wa_connection.dart';
import 'package:fc_whatsapp/src/connection/wa_server.dart';
import 'package:fc_whatsapp/src/connection/wa_version.dart';
import 'package:fc_whatsapp/src/linking/link_draft.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:logging/logging.dart';

const _patience = Duration(seconds: 30);

/// The values of these attributes say nothing about anybody.
const _open = {'type', 'xmlns', 'code', 'reason', 'from', 'to', 'class'};

Future<void> main() async {
  Logger.root.onRecord.listen(
    (record) => print('  log: ${record.message} ${record.error ?? ''}'),
  );
  final cancel = CancelToken();
  final revision = await _revision(cancel);
  final version = [2, 3000, WaVersion.newestKnown];
  print('We say $version. WhatsApp Web of today is ${revision ?? 'unknown'}.');

  final draft = LinkDraft(DateTime.now());
  final offer = Completer<int>();
  final WaConnection connection;
  try {
    connection = await WaConnection.open(
      WaServer(),
      link: draft.link,
      payload: registrationPayload(draft.link, draft.signedPreKey, version),
      clock: const SystemClock(),
      cancel: cancel,
      onStanza: (connection, stanza) {
        print(_outline(stanza));
        final device = stanza.child('pair-device');
        if (device == null) return;
        connection.confirm(stanza);
        final refs = device.childrenNamed('ref').length;
        if (!offer.isCompleted) offer.complete(refs);
      },
    );
  } on WaClosed catch (closed) {
    print('No connection: $closed');
    exit(1);
  }
  print('The server proved to be WhatsApp, and took the registration.');
  final end = await Future.any<Object>([offer.future, connection.done]).timeout(
    _patience,
    onTimeout: () => 'nothing for ${_patience.inSeconds} seconds',
  );
  await connection.close();
  print(end is int ? 'It offers $end pictures to scan.' : 'It ended: $end');
  exit(end is int ? 0 : 1);
}

Future<int?> _revision(CancelToken cancel) async {
  try {
    return await readRevision(cancel);
  } on Exception catch (error) {
    print('The version of today: ${error.runtimeType}');
    return null;
  }
}

String _outline(WaNode node, [String indent = '  ']) {
  final attributes = [
    for (final MapEntry(:key, :value) in node.attributes.entries)
      _open.contains(key) ? ' $key=$value' : ' $key',
  ].join();
  final content = switch (node.content) {
    final Uint8List bytes => ' (${bytes.length} bytes)',
    final String text => ' (text of ${text.length})',
    _ => '',
  };
  return [
    '$indent<${node.tag}$attributes>$content',
    for (final child in node.children) _outline(child, '$indent  '),
  ].join('\n');
}
